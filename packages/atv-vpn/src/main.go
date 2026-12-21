package main

import (
	"bufio"
	"bytes"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io/ioutil"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun"
)

const (
	pidFilePath      = "/var/run/atv-wg.pid"
	statusFilePath   = "/var/run/atv-wg.status"
	disabledFilePath = "/var/run/atv-wg.disabled"
	cmdFilePath      = "/tmp/atv-wg.cmd"
)

type WGConfig struct {
	PrivateKey          string
	Address             string
	MTU                 int
	PublicKey           string
	PresharedKey        string
	Endpoint            string
	AllowedIPs          []string
	PersistentKeepalive int
}

type Status struct {
	State           string `json:"state"`
	Interface       string `json:"interface"`
	Address         string `json:"address"`
	Endpoint        string `json:"endpoint"`
	RxBytes         int64  `json:"rx_bytes"`
	TxBytes         int64  `json:"tx_bytes"`
	LastHandshake   int64  `json:"last_handshake_sec"`
	HandshakeAgeSec int64  `json:"handshake_age_sec"`
	Error           string `json:"error"`
	UpdatedAt       int64  `json:"updated_at"`
}

func writeStatus(s Status) {
	s.UpdatedAt = time.Now().Unix()
	data, err := json.Marshal(s)
	if err != nil {
		return
	}
	tmp := statusFilePath + ".tmp"
	if err := ioutil.WriteFile(tmp, data, 0644); err == nil {
		_ = os.Rename(tmp, statusFilePath)
	}
}

func b64ToHex(b64 string) (string, error) {
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(b64))
	if err != nil {
		return "", err
	}
	if len(raw) != 32 {
		return "", fmt.Errorf("expected 32-byte key, got %d", len(raw))
	}
	return hex.EncodeToString(raw), nil
}

func parseConfig(path string) (*WGConfig, error) {
	raw, err := ioutil.ReadFile(path)
	if err != nil {
		return nil, err
	}
	text := string(raw)
	if strings.Contains(text, "REPLACE_WITH_") {
		return nil, fmt.Errorf("placeholder config not yet replaced")
	}

	cfg := &WGConfig{
		MTU:                 1380,
		PersistentKeepalive: 25,
	}
	section := ""
	scanner := bufio.NewScanner(strings.NewReader(text))
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";") {
			continue
		}
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			section = strings.ToLower(strings.TrimSpace(line[1 : len(line)-1]))
			continue
		}
		parts := strings.SplitN(line, "=", 2)
		if len(parts) != 2 {
			continue
		}
		key := strings.ToLower(strings.TrimSpace(parts[0]))
		val := strings.TrimSpace(parts[1])

		switch section {
		case "interface":
			switch key {
			case "privatekey":
				cfg.PrivateKey = val
			case "address":
				// Take first IPv4 address if comma-separated
				for _, a := range strings.Split(val, ",") {
					a = strings.TrimSpace(a)
					if !strings.Contains(a, ":") {
						cfg.Address = a
						break
					}
				}
			case "mtu":
				if m, err := strconv.Atoi(val); err == nil && m >= 1280 && m <= 1500 {
					cfg.MTU = m
				}
			}
		case "peer":
			switch key {
			case "publickey":
				cfg.PublicKey = val
			case "presharedkey":
				cfg.PresharedKey = val
			case "endpoint":
				cfg.Endpoint = val
			case "allowedips":
				for _, cidr := range strings.Split(val, ",") {
					cidr = strings.TrimSpace(cidr)
					if cidr != "" && !strings.Contains(cidr, ":") {
						cfg.AllowedIPs = append(cfg.AllowedIPs, cidr)
					}
				}
			case "persistentkeepalive":
				if k, err := strconv.Atoi(val); err == nil && k >= 0 {
					cfg.PersistentKeepalive = k
				}
			}
		}
	}

	if cfg.PrivateKey == "" || cfg.PublicKey == "" || cfg.Address == "" || cfg.Endpoint == "" {
		return nil, fmt.Errorf("incomplete wg0.conf (need PrivateKey, Address, PublicKey, Endpoint)")
	}
	if len(cfg.AllowedIPs) == 0 {
		return nil, fmt.Errorf("no IPv4 AllowedIPs in wg0.conf")
	}
	return cfg, nil
}

func resolveEndpoint(endpoint string) (string, error) {
	host, port, err := net.SplitHostPort(endpoint)
	if err != nil {
		return "", fmt.Errorf("invalid endpoint %q: %v", endpoint, err)
	}
	if ip := net.ParseIP(host); ip != nil && ip.To4() != nil {
		return net.JoinHostPort(ip.To4().String(), port), nil
	}
	ips, err := net.LookupIP(host)
	if err != nil {
		return "", fmt.Errorf("DNS lookup failed for %s: %v", host, err)
	}
	for _, ip := range ips {
		if v4 := ip.To4(); v4 != nil {
			return net.JoinHostPort(v4.String(), port), nil
		}
	}
	return "", fmt.Errorf("no IPv4 address found for %s", host)
}

func getDefaultRouteInfo() (gateway string, iface string) {
	out, err := exec.Command("/sbin/route", "-n", "get", "default").CombinedOutput()
	if err != nil {
		return "", ""
	}
	scanner := bufio.NewScanner(strings.NewReader(string(out)))
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if strings.HasPrefix(line, "gateway:") {
			gateway = strings.TrimSpace(strings.TrimPrefix(line, "gateway:"))
		} else if strings.HasPrefix(line, "interface:") {
			iface = strings.TrimSpace(strings.TrimPrefix(line, "interface:"))
		}
	}
	return gateway, iface
}

func getDefaultGateway() string {
	gw, _ := getDefaultRouteInfo()
	return gw
}

func configureInterfaceAndRoutes(ifname string, cfg *WGConfig, resolvedEndpoint string) error {
	ipStr := cfg.Address
	maskStr := "255.255.255.255"
	if ip, ipnet, err := net.ParseCIDR(cfg.Address); err == nil {
		ipStr = ip.String()
		if len(ipnet.Mask) == 4 {
			maskStr = fmt.Sprintf("%d.%d.%d.%d", ipnet.Mask[0], ipnet.Mask[1], ipnet.Mask[2], ipnet.Mask[3])
		}
	}

	// Bring up point-to-point utun interface
	cmd := exec.Command("/sbin/ifconfig", ifname, "inet", ipStr, ipStr, "netmask", maskStr, "mtu", strconv.Itoa(cfg.MTU), "up")
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("ifconfig failed: %v (%s)", err, strings.TrimSpace(string(out)))
	}

	epHost, _, _ := net.SplitHostPort(resolvedEndpoint)
	gw, physIface := getDefaultRouteInfo()

	// Add routes for AllowedIPs
	for _, cidr := range cfg.AllowedIPs {
		if cidr == "0.0.0.0/0" {
			// Pin endpoint host route to physical default gateway so WireGuard UDP never loops into utun
			if epHost != "" && gw != "" {
				_ = exec.Command("/sbin/route", "-n", "delete", "-host", epHost).Run()
				_ = exec.Command("/sbin/route", "-n", "add", "-host", epHost, gw).Run()
			}
			_ = exec.Command("/sbin/route", "-n", "delete", "-net", "0.0.0.0/1").Run()
			_ = exec.Command("/sbin/route", "-n", "delete", "-net", "128.0.0.0/1").Run()
			_ = exec.Command("/sbin/route", "-n", "add", "-net", "0.0.0.0/1", "-interface", ifname).Run()
			_ = exec.Command("/sbin/route", "-n", "add", "-net", "128.0.0.0/1", "-interface", ifname).Run()
			// Keep multicast (224.0.0.0/4: Bonjour/mDNS/Remote App/AirPlay) on local physical LAN interface
			if physIface != "" && physIface != ifname {
				_ = exec.Command("/sbin/route", "-n", "delete", "-net", "224.0.0.0/4").Run()
				_ = exec.Command("/sbin/route", "-n", "add", "-net", "224.0.0.0/4", "-interface", physIface).Run()
			}
		} else {
			_ = exec.Command("/sbin/route", "-n", "delete", "-net", cidr).Run()
			_ = exec.Command("/sbin/route", "-n", "add", "-net", cidr, "-interface", ifname).Run()
		}
	}
	return nil
}

func cleanupRoutes(cfg *WGConfig, resolvedEndpoint string) {
	epHost, _, _ := net.SplitHostPort(resolvedEndpoint)
	for _, cidr := range cfg.AllowedIPs {
		if cidr == "0.0.0.0/0" {
			_ = exec.Command("/sbin/route", "-n", "delete", "-net", "0.0.0.0/1").Run()
			_ = exec.Command("/sbin/route", "-n", "delete", "-net", "128.0.0.0/1").Run()
			_ = exec.Command("/sbin/route", "-n", "delete", "-net", "224.0.0.0/4").Run()
			if epHost != "" {
				_ = exec.Command("/sbin/route", "-n", "delete", "-host", epHost).Run()
			}
		} else {
			_ = exec.Command("/sbin/route", "-n", "delete", "-net", cidr).Run()
		}
	}
}

func buildUAPI(cfg *WGConfig, resolvedEndpoint string) (string, error) {
	privHex, err := b64ToHex(cfg.PrivateKey)
	if err != nil {
		return "", fmt.Errorf("invalid PrivateKey: %v", err)
	}
	pubHex, err := b64ToHex(cfg.PublicKey)
	if err != nil {
		return "", fmt.Errorf("invalid PublicKey: %v", err)
	}

	var b strings.Builder
	b.WriteString("private_key=" + privHex + "\n")
	b.WriteString("replace_peers=true\n")
	b.WriteString("public_key=" + pubHex + "\n")
	if cfg.PresharedKey != "" {
		pskHex, err := b64ToHex(cfg.PresharedKey)
		if err != nil {
			return "", fmt.Errorf("invalid PresharedKey: %v", err)
		}
		b.WriteString("preshared_key=" + pskHex + "\n")
	}
	b.WriteString("endpoint=" + resolvedEndpoint + "\n")
	if cfg.PersistentKeepalive > 0 {
		b.WriteString(fmt.Sprintf("persistent_keepalive_interval=%d\n", cfg.PersistentKeepalive))
	}
	for _, cidr := range cfg.AllowedIPs {
		b.WriteString("allowed_ip=" + cidr + "\n")
	}
	b.WriteString("\n")
	return b.String(), nil
}

func queryStats(dev *device.Device) (rx, tx, handshake int64) {
	var buf bytes.Buffer
	w := bufio.NewWriter(&buf)
	if err := dev.IpcGetOperation(w); err != nil {
		return 0, 0, 0
	}
	_ = w.Flush()
	scanner := bufio.NewScanner(&buf)
	for scanner.Scan() {
		line := scanner.Text()
		if strings.HasPrefix(line, "rx_bytes=") {
			rx, _ = strconv.ParseInt(strings.TrimPrefix(line, "rx_bytes="), 10, 64)
		} else if strings.HasPrefix(line, "tx_bytes=") {
			tx, _ = strconv.ParseInt(strings.TrimPrefix(line, "tx_bytes="), 10, 64)
		} else if strings.HasPrefix(line, "last_handshake_time_sec=") {
			handshake, _ = strconv.ParseInt(strings.TrimPrefix(line, "last_handshake_time_sec="), 10, 64)
		}
	}
	return rx, tx, handshake
}

func checkCmdFile() string {
	data, err := ioutil.ReadFile(cmdFilePath)
	if err != nil {
		return ""
	}
	_ = os.Remove(cmdFilePath)
	return strings.TrimSpace(string(data))
}

func main() {
	configPath := flag.String("config", "/etc/wireguard/wg0.conf", "Path to WireGuard config file")
	flag.Parse()

	_ = ioutil.WriteFile(pidFilePath, []byte(strconv.Itoa(os.Getpid())+"\n"), 0644)
	defer os.Remove(pidFilePath)

	sigCh := make(chan os.Signal, 4)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM, syscall.SIGUSR1, syscall.SIGUSR2)

	logger := device.NewLogger(device.LogLevelError, "(atv-wg) ")

	for {
		// Check disabled state
		if _, err := os.Stat(disabledFilePath); err == nil {
			writeStatus(Status{State: "disconnected", Error: ""})
			if waitForReconnect(sigCh) {
				return
			}
			continue
		}

		// Parse config
		cfg, err := parseConfig(*configPath)
		if err != nil {
			state := "error"
			if os.IsNotExist(err) || strings.Contains(err.Error(), "placeholder") {
				state = "unconfigured"
			}
			writeStatus(Status{State: state, Error: err.Error()})
			if sleepOrSignal(5*time.Second, sigCh) == "exit" {
				return
			}
			continue
		}

		writeStatus(Status{State: "connecting", Address: cfg.Address, Endpoint: cfg.Endpoint})

		// Resolve endpoint DNS (retries while Wi-Fi/Ethernet comes up)
		resolved, err := resolveEndpoint(cfg.Endpoint)
		if err != nil {
			writeStatus(Status{State: "connecting", Address: cfg.Address, Endpoint: cfg.Endpoint, Error: err.Error()})
			if sleepOrSignal(5*time.Second, sigCh) == "exit" {
				return
			}
			continue
		}

		// Create utun
		tunDev, err := tun.CreateTUN("utun", cfg.MTU)
		if err != nil {
			writeStatus(Status{State: "error", Address: cfg.Address, Endpoint: cfg.Endpoint, Error: "CreateTUN: " + err.Error()})
			if sleepOrSignal(5*time.Second, sigCh) == "exit" {
				return
			}
			continue
		}
		ifname, _ := tunDev.Name()

		wgDev := device.NewDevice(tunDev, logger)
		uapi, err := buildUAPI(cfg, resolved)
		if err != nil {
			wgDev.Close()
			writeStatus(Status{State: "error", Interface: ifname, Address: cfg.Address, Endpoint: cfg.Endpoint, Error: err.Error()})
			if sleepOrSignal(5*time.Second, sigCh) == "exit" {
				return
			}
			continue
		}

		if err := wgDev.IpcSetOperation(bufio.NewReader(strings.NewReader(uapi))); err != nil {
			wgDev.Close()
			writeStatus(Status{State: "error", Interface: ifname, Address: cfg.Address, Endpoint: cfg.Endpoint, Error: "UAPI: " + err.Error()})
			if sleepOrSignal(5*time.Second, sigCh) == "exit" {
				return
			}
			continue
		}

		if err := configureInterfaceAndRoutes(ifname, cfg, resolved); err != nil {
			wgDev.Close()
			writeStatus(Status{State: "error", Interface: ifname, Address: cfg.Address, Endpoint: cfg.Endpoint, Error: err.Error()})
			if sleepOrSignal(5*time.Second, sigCh) == "exit" {
				return
			}
			continue
		}

		wgDev.Up()
		activeGW := getDefaultGateway()
		fmt.Printf("atv-wg: tunnel up on %s -> %s (%s) via gw %s\n", ifname, cfg.Endpoint, resolved, activeGW)

		// Active monitoring loop
		ticker := time.NewTicker(2 * time.Second)
		shouldExit := false
		shouldReload := false
		staleCount := 0

		for !shouldExit && !shouldReload {
			select {
			case sig := <-sigCh:
				switch sig {
				case syscall.SIGINT, syscall.SIGTERM:
					shouldExit = true
				case syscall.SIGUSR1:
					shouldReload = true
				case syscall.SIGUSR2:
					_ = ioutil.WriteFile(disabledFilePath, []byte("1\n"), 0644)
					shouldReload = true
				}
			case <-ticker.C:
				switch checkCmdFile() {
				case "reconnect", "up":
					_ = os.Remove(disabledFilePath)
					shouldReload = true
					continue
				case "disconnect", "down":
					_ = ioutil.WriteFile(disabledFilePath, []byte("1\n"), 0644)
					shouldReload = true
					continue
				}
				if _, err := os.Stat(disabledFilePath); err == nil {
					shouldReload = true
					continue
				}

				// Detect Wi-Fi / Ethernet network change (default gateway changed) and reload cleanly
				curGW := getDefaultGateway()
				if curGW != "" && activeGW != "" && curGW != activeGW {
					fmt.Printf("atv-wg: physical gateway changed (%s -> %s), reconnecting\n", activeGW, curGW)
					shouldReload = true
					continue
				}

				rx, tx, hs := queryStats(wgDev)
				now := time.Now().Unix()
				age := int64(-1)
				state := "connecting"
				if hs > 0 {
					age = now - hs
					if age < 180 {
						state = "connected"
						staleCount = 0
					} else {
						staleCount++
					}
				} else {
					staleCount++
				}

				writeStatus(Status{
					State:           state,
					Interface:       ifname,
					Address:         cfg.Address,
					Endpoint:        cfg.Endpoint,
					RxBytes:         rx,
					TxBytes:         tx,
					LastHandshake:   hs,
					HandshakeAgeSec: age,
				})

				// Re-resolve endpoint & re-pin routes if handshake hasn't succeeded after 30s
				if staleCount > 15 {
					fmt.Printf("atv-wg: handshake stale for 30s, reloading tunnel & routes\n")
					shouldReload = true
					continue
				}
			}
		}

		ticker.Stop()
		cleanupRoutes(cfg, resolved)
		wgDev.Close()
		if shouldExit {
			writeStatus(Status{State: "stopped"})
			return
		}
	}
}

func waitForReconnect(sigCh chan os.Signal) bool {
	ticker := time.NewTicker(1 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case sig := <-sigCh:
			if sig == syscall.SIGINT || sig == syscall.SIGTERM {
				return true
			}
			if sig == syscall.SIGUSR1 {
				_ = os.Remove(disabledFilePath)
				return false
			}
		case <-ticker.C:
			cmd := checkCmdFile()
			if cmd == "reconnect" || cmd == "up" {
				_ = os.Remove(disabledFilePath)
				return false
			}
			if _, err := os.Stat(disabledFilePath); os.IsNotExist(err) {
				return false
			}
		}
	}
}

func sleepOrSignal(d time.Duration, sigCh chan os.Signal) string {
	timer := time.NewTimer(d)
	defer timer.Stop()
	ticker := time.NewTicker(1 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case sig := <-sigCh:
			if sig == syscall.SIGINT || sig == syscall.SIGTERM {
				return "exit"
			}
			if sig == syscall.SIGUSR2 {
				_ = ioutil.WriteFile(disabledFilePath, []byte("1\n"), 0644)
			}
			return "reload"
		case <-ticker.C:
			cmd := checkCmdFile()
			if cmd == "reconnect" || cmd == "up" {
				_ = os.Remove(disabledFilePath)
				return "reload"
			}
			if cmd == "disconnect" || cmd == "down" {
				_ = ioutil.WriteFile(disabledFilePath, []byte("1\n"), 0644)
				return "reload"
			}
		case <-timer.C:
			return "timeout"
		}
	}
}
