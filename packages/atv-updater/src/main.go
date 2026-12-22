package main

import (
	"crypto/tls"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"io/ioutil"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const (
	defaultRepo = "weegeeday/Jellyfin-ATV"
	configDir   = "/etc/atv-updater"
	configFile  = "/etc/atv-updater/config.json"
	versionFile = "/etc/atv-updater/version"
	statusFile  = "/var/run/atv-updater.status"
	lockFile    = "/var/run/atv-updater.lock"
	cmdFile     = "/tmp/atv-updater.cmd"
	tmpDir      = "/tmp/atv-updater"
)

type Config struct {
	Repo        string `json:"repo"`
	AutoInstall bool   `json:"auto_install"`
}

type Status struct {
	State            string `json:"state"`
	DeviceTag        string `json:"device_tag"`
	InstalledVersion string `json:"installed_version"`
	LatestVersion    string `json:"latest_version"`
	Error            string `json:"error"`
	UpdatedAt        int64  `json:"updated_at"`
}

func detectDeviceTag() string {
	out, err := exec.Command("sysctl", "-n", "hw.machine").Output()
	if err == nil {
		m := strings.TrimSpace(string(out))
		if strings.HasPrefix(m, "AppleTV2") {
			return "atv2"
		}
		if strings.HasPrefix(m, "AppleTV3") {
			return "atv3"
		}
	}
	return "unknown"
}

type GHAsset struct {
	Name               string `json:"name"`
	BrowserDownloadURL string `json:"browser_download_url"`
	Size               int64  `json:"size"`
}

type GHRelease struct {
	TagName    string    `json:"tag_name"`
	Name       string    `json:"name"`
	Draft      bool      `json:"draft"`
	Prerelease bool      `json:"prerelease"`
	Assets     []GHAsset `json:"assets"`
}

func loadConfig() Config {
	cfg := Config{Repo: defaultRepo, AutoInstall: true}
	if raw, err := ioutil.ReadFile(configFile); err == nil {
		_ = json.Unmarshal(raw, &cfg)
	}
	if cfg.Repo == "" {
		cfg.Repo = defaultRepo
	}
	return cfg
}

func readInstalledVersion() string {
	raw, err := ioutil.ReadFile(versionFile)
	if err != nil {
		return "none"
	}
	v := strings.TrimSpace(string(raw))
	if v == "" {
		return "none"
	}
	return v
}

func writeInstalledVersion(ver string) {
	_ = os.MkdirAll(configDir, 0755)
	_ = ioutil.WriteFile(versionFile, []byte(strings.TrimSpace(ver)+"\n"), 0644)
}

func writeStatus(s Status) {
	s.UpdatedAt = time.Now().Unix()
	data, err := json.Marshal(s)
	if err != nil {
		return
	}
	tmp := statusFile + ".tmp"
	if err := ioutil.WriteFile(tmp, data, 0644); err == nil {
		_ = os.Rename(tmp, statusFile)
	}
}

func newHTTPClient() *http.Client {
	// iOS 6.1.4's 2013 system CA bundle has expired roots for GitHub/DigiCert,
	// so we use Go's native TLS 1.2 transport directly.
	tr := &http.Transport{
		TLSClientConfig: &tls.Config{
			MinVersion:         tls.VersionTLS12,
			InsecureSkipVerify: true,
		},
		ResponseHeaderTimeout: 20 * time.Second,
	}
	return &http.Client{
		Transport: tr,
		Timeout:   120 * time.Second,
	}
}

func fetchLatestRelease(client *http.Client, repo string) (*GHRelease, error) {
	url := fmt.Sprintf("https://api.github.com/repos/%s/releases/latest", repo)
	req, err := http.NewRequest("GET", url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "Jellyfin-ATV-Updater/1.0")
	req.Header.Set("Accept", "application/vnd.github+json")

	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	if resp.StatusCode != 200 {
		body, _ := ioutil.ReadAll(io.LimitReader(resp.Body, 512))
		return nil, fmt.Errorf("github HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}

	var rel GHRelease
	if err := json.NewDecoder(resp.Body).Decode(&rel); err != nil {
		return nil, err
	}
	if rel.TagName == "" {
		return nil, fmt.Errorf("empty tag_name in release")
	}
	return &rel, nil
}

func downloadDeb(client *http.Client, url, dest string, expectedSize int64) error {
	var lastErr error
	for attempt := 0; attempt < 2; attempt++ {
		if attempt > 0 {
			time.Sleep(2 * time.Second)
		}
		if err := downloadDebOnce(client, url, dest, expectedSize); err != nil {
			lastErr = err
			continue
		}
		return nil
	}
	return lastErr
}

func downloadDebOnce(client *http.Client, url, dest string, expectedSize int64) error {
	req, err := http.NewRequest("GET", url, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "Jellyfin-ATV-Updater/1.0")

	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode != 200 {
		return fmt.Errorf("download HTTP %d", resp.StatusCode)
	}

	f, err := os.Create(dest)
	if err != nil {
		return err
	}
	written, copyErr := io.Copy(f, resp.Body)
	closeErr := f.Close()
	if copyErr != nil {
		_ = os.Remove(dest)
		return copyErr
	}
	if closeErr != nil {
		_ = os.Remove(dest)
		return closeErr
	}
	if expectedSize > 0 && written != expectedSize {
		_ = os.Remove(dest)
		return fmt.Errorf("truncated download: got %d of %d bytes", written, expectedSize)
	}

	// Verify Debian archive magic "!<arch>\n"
	hdr := make([]byte, 8)
	rf, err := os.Open(dest)
	if err != nil {
		return err
	}
	_, err = io.ReadFull(rf, hdr)
	rf.Close()
	if err != nil || string(hdr) != "!<arch>\n" {
		_ = os.Remove(dest)
		return fmt.Errorf("invalid .deb archive header")
	}
	return nil
}

func acquireLock() bool {
	if fi, err := os.Stat(lockFile); err == nil {
		// Check if the owning PID is still alive; immediately reclaim if dead.
		alive := false
		if raw, rerr := ioutil.ReadFile(lockFile); rerr == nil {
			if pid, perr := strconv.Atoi(strings.TrimSpace(string(raw))); perr == nil && pid > 1 && pid != os.Getpid() {
				if syscall.Kill(pid, 0) == nil {
					alive = true
				}
			}
		}
		if alive && time.Since(fi.ModTime()) < 15*time.Minute {
			return false
		}
	}
	_ = ioutil.WriteFile(lockFile, []byte(fmt.Sprintf("%d\n", os.Getpid())), 0644)
	return true
}

func checkCmdFile() string {
	raw, err := ioutil.ReadFile(cmdFile)
	if err != nil {
		return ""
	}
	_ = os.Remove(cmdFile)
	return strings.TrimSpace(strings.ToLower(string(raw)))
}

func runUpdateCycle(checkOnly, force bool) {
	if !acquireLock() {
		log.Printf("Another atv-updater run is active; skipping")
		return
	}
	defer os.Remove(lockFile)

	cfg := loadConfig()
	devTag := detectDeviceTag()
	installed := readInstalledVersion()
	if devTag == "unknown" {
		log.Printf("Unsupported/unknown hardware model; refusing to update")
		writeStatus(Status{State: "error", DeviceTag: devTag, InstalledVersion: installed, Error: "unknown Apple TV model"})
		return
	}
	writeStatus(Status{State: "checking", DeviceTag: devTag, InstalledVersion: installed})

	client := newHTTPClient()
	rel, err := fetchLatestRelease(client, cfg.Repo)
	if err != nil {
		log.Printf("Update check failed: %v", err)
		writeStatus(Status{State: "error", DeviceTag: devTag, InstalledVersion: installed, Error: err.Error()})
		return
	}

	log.Printf("Device=%s Installed=%s Latest=%s (%d assets)", devTag, installed, rel.TagName, len(rel.Assets))

	if !force && rel.TagName == installed {
		writeStatus(Status{State: "up_to_date", DeviceTag: devTag, InstalledVersion: installed, LatestVersion: rel.TagName})
		return
	}

	if checkOnly || !cfg.AutoInstall {
		writeStatus(Status{State: "update_available", DeviceTag: devTag, InstalledVersion: installed, LatestVersion: rel.TagName})
		return
	}

	// Strictly match .deb assets for this Apple TV generation (_atv2_ or _atv3_)
	tagNeedle := "_" + devTag + "_"
	var normalAssets, updaterAssets []GHAsset
	for _, a := range rel.Assets {
		if !strings.HasSuffix(a.Name, ".deb") || !strings.HasPrefix(a.Name, "com.custom.atv-") {
			continue
		}
		if !strings.Contains(a.Name, tagNeedle) {
			continue
		}
		if strings.Contains(a.Name, "atv-updater") {
			updaterAssets = append(updaterAssets, a)
		} else {
			normalAssets = append(normalAssets, a)
		}
	}
	assets := append(normalAssets, updaterAssets...)
	if len(assets) == 0 {
		log.Printf("No %s .deb assets found in release %s (skipping to protect device)", devTag, rel.TagName)
		writeStatus(Status{State: "error", DeviceTag: devTag, InstalledVersion: installed, LatestVersion: rel.TagName, Error: fmt.Sprintf("no %s packages in %s", devTag, rel.TagName)})
		return
	}

	_ = exec.Command("/bin/rm", "-rf", tmpDir).Run()
	_ = os.MkdirAll(tmpDir, 0755)
	cleanupTmp := true
	defer func() {
		if cleanupTmp {
			_ = exec.Command("/bin/rm", "-rf", tmpDir).Run()
		}
	}()

	writeStatus(Status{State: "downloading", DeviceTag: devTag, InstalledVersion: installed, LatestVersion: rel.TagName})
	var debPaths []string
	for _, a := range assets {
		dest := filepath.Join(tmpDir, a.Name)
		log.Printf("Downloading %s (%d bytes)...", a.Name, a.Size)
		if err := downloadDeb(client, a.BrowserDownloadURL, dest, a.Size); err != nil {
			log.Printf("Failed downloading %s: %v", a.Name, err)
			writeStatus(Status{State: "error", DeviceTag: devTag, InstalledVersion: installed, LatestVersion: rel.TagName, Error: err.Error()})
			return
		}
		debPaths = append(debPaths, dest)
	}

	writeStatus(Status{State: "installing", DeviceTag: devTag, InstalledVersion: installed, LatestVersion: rel.TagName})
	var selfDeb string
	for _, p := range debPaths {
		if strings.Contains(filepath.Base(p), "atv-updater") {
			selfDeb = p
			continue
		}
		log.Printf("Installing %s...", filepath.Base(p))
		cmd := exec.Command("dpkg", "-i", p)
		out, err := cmd.CombinedOutput()
		if err != nil {
			log.Printf("dpkg -i %s failed: %v\n%s", filepath.Base(p), err, string(out))
			writeStatus(Status{State: "error", DeviceTag: devTag, InstalledVersion: installed, LatestVersion: rel.TagName, Error: fmt.Sprintf("dpkg failed on %s", filepath.Base(p))})
			return
		}
	}

	writeInstalledVersion(rel.TagName)
	writeStatus(Status{State: "up_to_date", DeviceTag: devTag, InstalledVersion: rel.TagName, LatestVersion: rel.TagName})
	log.Printf("Successfully updated (%s) to %s!", devTag, rel.TagName)

	if selfDeb != "" {
		// Install atv-updater in a detached session so launchctl unload in prerm/postinst
		// cannot kill dpkg before postinst reloads the updated daemon.
		cleanupTmp = false
		log.Printf("Spawning detached self-update for %s...", filepath.Base(selfDeb))
		shCmd := fmt.Sprintf("sleep 1; dpkg -i %q; rm -rf %q", selfDeb, tmpDir)
		cmd := exec.Command("/bin/sh", "-c", shCmd)
		cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
		if err := cmd.Start(); err != nil {
			log.Printf("Failed starting detached self-update: %v", err)
		}
	}
}

func main() {
	checkOnly := flag.Bool("check", false, "Only check for updates without installing")
	force := flag.Bool("force", false, "Install latest release even if version matches")
	daemon := flag.Bool("daemon", false, "Run continuously, checking once on boot and watching /tmp/atv-updater.cmd")
	bootDelay := flag.Int("delay", 0, "Seconds to wait before initial check")
	flag.Parse()

	log.SetFlags(log.LstdFlags)

	if !*daemon {
		if *bootDelay > 0 {
			time.Sleep(time.Duration(*bootDelay) * time.Second)
		}
		runUpdateCycle(*checkOnly, *force)
		return
	}

	log.Printf("atv-updater daemon started (device=%s, delay=%ds)", detectDeviceTag(), *bootDelay)
	writeStatus(Status{State: "idle", DeviceTag: detectDeviceTag(), InstalledVersion: readInstalledVersion()})

	bootCheckDone := false
	bootCheckAt := time.Now().Add(time.Duration(*bootDelay) * time.Second)
	ticker := time.NewTicker(1 * time.Second)
	defer ticker.Stop()

	for range ticker.C {
		switch checkCmdFile() {
		case "update", "check":
			log.Printf("On-demand update triggered from Settings")
			runUpdateCycle(false, false)
			bootCheckDone = true
			continue
		case "force":
			log.Printf("Force update triggered")
			runUpdateCycle(false, true)
			bootCheckDone = true
			continue
		}
		if !bootCheckDone && time.Now().After(bootCheckAt) {
			bootCheckDone = true
			runUpdateCycle(false, false)
		}
	}
}
