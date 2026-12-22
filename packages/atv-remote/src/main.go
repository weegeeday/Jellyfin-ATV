package main

import (
	"crypto/cipher"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha512"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"io/ioutil"
	"log"
	"math"
	"math/big"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/chacha20poly1305"
	"golang.org/x/crypto/curve25519"
	"golang.org/x/crypto/hkdf"
)

const (
	listenAddr     = ":49152"
	configDir      = "/etc/atv-remote"
	identityFile   = "/etc/atv-remote/identity.json"
	clientsFile    = "/etc/atv-remote/clients.json"
	bridgeSockPath = "/var/run/atv-remote.sock"
	eventsSockPath = "/var/run/atv-remote-events.sock"
)

// Companion Link frame types.
const (
	FrameUnknown               byte = 0
	FrameNoOp                  byte = 1
	FramePSStart               byte = 3
	FramePSNext                byte = 4
	FramePVStart               byte = 5
	FramePVNext                byte = 6
	FrameUOPACK                byte = 7
	FrameEOPACK                byte = 8
	FramePOPACK                byte = 9
	FrameSessionStartRequest   byte = 16
	FrameSessionStartResponse  byte = 17
	FrameSessionData           byte = 18
)

// Companion HID commands.
const (
	HidUp        = 1
	HidDown      = 2
	HidLeft      = 3
	HidRight     = 4
	HidMenu      = 5
	HidSelect    = 6
	HidHome      = 7
	HidVolumeUp  = 8
	HidVolumeDn  = 9
	HidSiri      = 10
	HidScreensav = 11
	HidSleep     = 12
	HidWake      = 13
	HidPlayPause = 14
)

// BackRow BREventRemoteAction values (Apple TV 2 / 3).
const (
	BRActionMenu     = 1
	BRActionMenuHold = 2
	BRActionUp       = 3
	BRActionDown     = 4
	BRActionSelect   = 5
	BRActionLeft     = 6
	BRActionRight    = 7
	BRActionPlayNew  = 10
	BRActionSkipFwd  = 20
	BRActionSkipBack = 21
)

type ServerIdentity struct {
	ServerID    string `json:"server_id"`
	PrivateSeed string `json:"private_seed"`
	AltIRK      string `json:"alt_irk"`
	AccountID   string `json:"account_id"`
	MAC         string `json:"mac"`
	DeviceName  string `json:"device_name"`
}

type ServerState struct {
	mu       sync.Mutex
	id       ServerIdentity
	signKey  ed25519.PrivateKey
	pubKey   ed25519.PublicKey
	macBytes []byte
	altIRK   []byte
	clients  map[string][]byte // clientID -> ed25519 pubkey

	// Remote Text Input (iPhone keyboard) state
	rtiActive  bool
	rtiUUID    [16]byte
	rtiText    string
	rtiSecure  bool
	rtiClients map[*CompanionConn]bool
}

func randomUUID() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("%08X-%04X-%04X-%04X-%012X",
		b[0:4], b[4:6], b[6:8], b[8:10], b[10:16])
}

func detectMAC() []byte {
	ifaces, err := net.Interfaces()
	if err == nil {
		for _, pref := range []string{"en0", "en1"} {
			for _, ifc := range ifaces {
				if ifc.Name == pref && len(ifc.HardwareAddr) == 6 {
					cp := make([]byte, 6)
					copy(cp, ifc.HardwareAddr)
					return cp
				}
			}
		}
	}
	b := make([]byte, 6)
	_, _ = rand.Read(b)
	b[0] = (b[0] & 0xfe) | 0x02
	return b
}

func loadOrCreateState() (*ServerState, error) {
	if err := os.MkdirAll(configDir, 0755); err != nil {
		return nil, err
	}

	var id ServerIdentity
	if raw, err := ioutil.ReadFile(identityFile); err == nil {
		_ = json.Unmarshal(raw, &id)
	}

	changed := false
	if id.ServerID == "" {
		id.ServerID = randomUUID()
		changed = true
	}
	if len(id.PrivateSeed) != 64 {
		seed := make([]byte, 32)
		_, _ = rand.Read(seed)
		id.PrivateSeed = hex.EncodeToString(seed)
		changed = true
	}
	if len(id.AltIRK) != 32 {
		irk := make([]byte, 16)
		_, _ = rand.Read(irk)
		id.AltIRK = hex.EncodeToString(irk)
		changed = true
	}
	if id.AccountID == "" {
		id.AccountID = randomUUID()
		changed = true
	}
	if id.MAC == "" {
		mac := detectMAC()
		id.MAC = hex.EncodeToString(mac)
		changed = true
	}
	if id.DeviceName == "" {
		hn, _ := os.Hostname()
		hn = strings.TrimSuffix(hn, ".local")
		if hn == "" {
			hn = "Apple TV"
		}
		id.DeviceName = hn
		changed = true
	}

	if changed {
		data, _ := json.MarshalIndent(id, "", "  ")
		_ = ioutil.WriteFile(identityFile, data, 0600)
	}

	seed, err := hex.DecodeString(id.PrivateSeed)
	if err != nil {
		return nil, err
	}
	signKey := ed25519.NewKeyFromSeed(seed)
	pubKey := signKey.Public().(ed25519.PublicKey)
	macBytes, _ := hex.DecodeString(id.MAC)
	altIRK, _ := hex.DecodeString(id.AltIRK)

	st := &ServerState{
		id:         id,
		signKey:    signKey,
		pubKey:     pubKey,
		macBytes:   macBytes,
		altIRK:     altIRK,
		clients:    make(map[string][]byte),
		rtiClients: make(map[*CompanionConn]bool),
	}

	// Load paired clients
	if raw, err := ioutil.ReadFile(clientsFile); err == nil {
		var saved map[string]string
		if json.Unmarshal(raw, &saved) == nil {
			for cid, hexPub := range saved {
				if pb, err := hex.DecodeString(hexPub); err == nil && len(pb) == ed25519.PublicKeySize {
					st.clients[cid] = pb
				}
			}
		}
	}

	log.Printf("Identity loaded: name=%q id=%s clients=%d", id.DeviceName, id.ServerID, len(st.clients))
	return st, nil
}

func (st *ServerState) saveClient(clientID string, pubKey []byte) {
	st.mu.Lock()
	defer st.mu.Unlock()
	cp := make([]byte, len(pubKey))
	copy(cp, pubKey)
	st.clients[clientID] = cp

	out := make(map[string]string, len(st.clients))
	for k, v := range st.clients {
		out[k] = hex.EncodeToString(v)
	}
	data, _ := json.MarshalIndent(out, "", "  ")
	_ = ioutil.WriteFile(clientsFile, data, 0600)
	log.Printf("Saved paired client %s (total=%d)", clientID, len(st.clients))
}

func (st *ServerState) lookupClient(clientID string) ([]byte, bool) {
	st.mu.Lock()
	defer st.mu.Unlock()
	k, ok := st.clients[clientID]
	return k, ok
}

func (st *ServerState) registerRTIClient(c *CompanionConn) map[string]interface{} {
	st.mu.Lock()
	defer st.mu.Unlock()
	st.rtiClients[c] = true
	if st.rtiActive {
		tiD := BuildRTISessionPayload(st.rtiUUID, st.rtiText, st.rtiSecure, st.id.DeviceName)
		return map[string]interface{}{"_tiD": tiD}
	}
	return map[string]interface{}{}
}

func (st *ServerState) unregisterRTIClient(c *CompanionConn) {
	st.mu.Lock()
	defer st.mu.Unlock()
	delete(st.rtiClients, c)
}

func (st *ServerState) onTextEntryStart(text string, secure bool) {
	st.mu.Lock()
	_, _ = rand.Read(st.rtiUUID[:])
	st.rtiUUID[6] = (st.rtiUUID[6] & 0x0f) | 0x40
	st.rtiUUID[8] = (st.rtiUUID[8] & 0x3f) | 0x80
	st.rtiActive = true
	st.rtiText = text
	st.rtiSecure = secure
	tiD := BuildRTISessionPayload(st.rtiUUID, text, secure, st.id.DeviceName)
	var targets []*CompanionConn
	for cli := range st.rtiClients {
		targets = append(targets, cli)
	}
	st.mu.Unlock()

	log.Printf("RTI text_start (secure=%v, len=%d) -> notifying %d client(s)", secure, len(text), len(targets))
	for _, cli := range targets {
		cli.sendEvent("_tiStarted", 1234, map[string]interface{}{"_tiD": tiD})
	}
}

func (st *ServerState) onTextEntryStop() {
	st.mu.Lock()
	wasActive := st.rtiActive
	st.rtiActive = false
	tiD := BuildRTISessionPayload(st.rtiUUID, "", false, st.id.DeviceName)
	var targets []*CompanionConn
	for cli := range st.rtiClients {
		targets = append(targets, cli)
	}
	st.mu.Unlock()

	if !wasActive {
		return
	}
	log.Printf("RTI text_stop -> notifying %d client(s)", len(targets))
	for _, cli := range targets {
		cli.sendEvent("_tiStopped", 1234, map[string]interface{}{"_tiD": tiD})
	}
}

func startEventsServer(st *ServerState) {
	_ = os.Remove(eventsSockPath)
	ln, err := net.Listen("unix", eventsSockPath)
	if err != nil {
		log.Printf("Failed to listen on %s: %v", eventsSockPath, err)
		return
	}
	_ = os.Chmod(eventsSockPath, 0666)
	log.Printf("Listening for bridge events on %s", eventsSockPath)

	for {
		conn, err := ln.Accept()
		if err != nil {
			time.Sleep(100 * time.Millisecond)
			continue
		}
		go func(c net.Conn) {
			defer c.Close()
			raw, err := ioutil.ReadAll(c)
			if err != nil || len(raw) == 0 {
				return
			}
			var ev struct {
				Event  string `json:"event"`
				Text   string `json:"text"`
				Secure bool   `json:"secure"`
			}
			if json.Unmarshal(raw, &ev) != nil {
				return
			}
			switch ev.Event {
			case "text_start":
				st.onTextEntryStart(ev.Text, ev.Secure)
			case "text_stop":
				st.onTextEntryStop()
			}
		}(conn)
	}
}

// --- Crypto Helpers ---

func hkdfSHA512(secret []byte, salt, info string) ([]byte, error) {
	var saltBytes []byte
	if salt != "" {
		saltBytes = []byte(salt)
	}
	r := hkdf.New(sha512.New, secret, saltBytes, []byte(info))
	key := make([]byte, 32)
	if _, err := io.ReadFull(r, key); err != nil {
		return nil, err
	}
	return key, nil
}

func hapEncrypt(key []byte, nonceLabel string, plaintext []byte) ([]byte, error) {
	aead, err := chacha20poly1305.New(key)
	if err != nil {
		return nil, err
	}
	var nonce [12]byte
	// 4 leading zero bytes + 8-byte label (e.g. "PS-Msg06", "PV-Msg02")
	copy(nonce[12-len(nonceLabel):], []byte(nonceLabel))
	return aead.Seal(nil, nonce[:], plaintext, nil), nil
}

func hapDecrypt(key []byte, nonceLabel string, ciphertext []byte) ([]byte, error) {
	aead, err := chacha20poly1305.New(key)
	if err != nil {
		return nil, err
	}
	var nonce [12]byte
	copy(nonce[12-len(nonceLabel):], []byte(nonceLabel))
	return aead.Open(nil, nonce[:], ciphertext, nil)
}

func generatePIN() string {
	n, err := rand.Int(rand.Reader, big.NewInt(10000))
	if err != nil {
		return "1234"
	}
	return fmt.Sprintf("%04d", n.Int64())
}

// --- Bridge IPC to AppleTV.app ---

func sendBridgeCmd(payload map[string]interface{}) {
	conn, err := net.DialTimeout("unix", bridgeSockPath, 500*time.Millisecond)
	if err != nil {
		log.Printf("bridge dial error (%s): %v", bridgeSockPath, err)
		return
	}
	defer conn.Close()
	_ = conn.SetWriteDeadline(time.Now().Add(500 * time.Millisecond))
	b, err := json.Marshal(payload)
	if err != nil {
		return
	}
	b = append(b, '\n')
	_, _ = conn.Write(b)
}

func bridgeKey(action int, value int) {
	sendBridgeCmd(map[string]interface{}{
		"cmd":    "key",
		"action": action,
		"value":  value,
	})
}

func bridgeKeyTap(action int) {
	bridgeKey(action, 1)
	// Directional arrows in BackRow auto-repeat until a value=0 release event arrives.
	// Discrete buttons (Select, Menu, PlayPause) fire on value=1 only.
	switch action {
	case BRActionUp, BRActionDown, BRActionLeft, BRActionRight:
		time.Sleep(30 * time.Millisecond)
		bridgeKey(action, 0)
	}
}

func bridgeShowPIN(pin string) {
	sendBridgeCmd(map[string]interface{}{
		"cmd": "show_pin",
		"pin": pin,
	})
}

func bridgeHidePIN() {
	sendBridgeCmd(map[string]interface{}{
		"cmd": "hide_pin",
	})
}

// --- Per-Connection Handler ---

type CompanionConn struct {
	state *ServerState
	conn  net.Conn
	wmu   sync.Mutex

	// Transport encryption (enabled after PV M4)
	encrypted  bool
	outCipher  cipher.AEAD
	inCipher   cipher.AEAD
	outCounter uint64
	inCounter  uint64

	// Pair-Setup state
	srp        *SRPServer
	pinVisible bool

	// Pair-Verify state
	pvShared       []byte
	pvServerPub    []byte
	pvClientPub    []byte
	pvSessionKey   []byte
	pvOutKey       []byte
	pvInKey        []byte

	// Session / Touchpad state
	clientSID   int64
	touchDown   bool
	touchMoved  bool
	touchStartX float64
	touchStartY float64
	lastSwipeAt time.Time
}

func (c *CompanionConn) sendFrame(frameType byte, obj interface{}) error {
	payload, err := OPACKPack(obj)
	if err != nil {
		return err
	}
	return c.sendRawFrame(frameType, payload)
}

func (c *CompanionConn) sendRawFrame(frameType byte, payload []byte) error {
	c.wmu.Lock()
	defer c.wmu.Unlock()

	outLen := len(payload)
	if c.encrypted && outLen > 0 {
		outLen += 16 // Poly1305 tag
	}
	header := [4]byte{
		frameType,
		byte(outLen >> 16),
		byte(outLen >> 8),
		byte(outLen),
	}

	wirePayload := payload
	if c.encrypted && len(payload) > 0 {
		var nonce [12]byte
		binary.LittleEndian.PutUint64(nonce[0:8], c.outCounter)
		c.outCounter++
		wirePayload = c.outCipher.Seal(nil, nonce[:], payload, header[:])
	}

	if _, err := c.conn.Write(header[:]); err != nil {
		return err
	}
	if len(wirePayload) > 0 {
		if _, err := c.conn.Write(wirePayload); err != nil {
			return err
		}
	}
	return nil
}

func (c *CompanionConn) readFrame() (byte, []byte, error) {
	var header [4]byte
	if _, err := io.ReadFull(c.conn, header[:]); err != nil {
		return 0, nil, err
	}
	frameType := header[0]
	payloadLen := (int(header[1]) << 16) | (int(header[2]) << 8) | int(header[3])
	if payloadLen > 4*1024*1024 {
		return 0, nil, fmt.Errorf("frame too large: %d", payloadLen)
	}
	payload := make([]byte, payloadLen)
	if payloadLen > 0 {
		if _, err := io.ReadFull(c.conn, payload); err != nil {
			return 0, nil, err
		}
	}

	if c.encrypted && len(payload) > 0 {
		var nonce [12]byte
		binary.LittleEndian.PutUint64(nonce[0:8], c.inCounter)
		c.inCounter++
		plain, err := c.inCipher.Open(nil, nonce[:], payload, header[:])
		if err != nil {
			return 0, nil, fmt.Errorf("decrypt failed (counter=%d): %v", c.inCounter-1, err)
		}
		payload = plain
	}

	return frameType, payload, nil
}

func (c *CompanionConn) serve() {
	defer func() {
		c.state.unregisterRTIClient(c)
		if c.pinVisible {
			bridgeHidePIN()
		}
		c.conn.Close()
		log.Printf("[%s] disconnected", c.conn.RemoteAddr())
	}()

	log.Printf("[%s] connected", c.conn.RemoteAddr())

	for {
		frameType, payload, err := c.readFrame()
		if err != nil {
			if err != io.EOF {
				log.Printf("[%s] read error: %v", c.conn.RemoteAddr(), err)
			}
			return
		}

		if frameType == FrameNoOp {
			continue
		}

		if len(payload) == 0 {
			continue
		}

		unpacked, err := OPACKUnpack(payload)
		if err != nil {
			log.Printf("[%s] opack unpack error (frame=%d): %v", c.conn.RemoteAddr(), frameType, err)
			continue
		}
		dict, ok := unpacked.(map[string]interface{})
		if !ok {
			log.Printf("[%s] unexpected non-dict opack (frame=%d): %T", c.conn.RemoteAddr(), frameType, unpacked)
			continue
		}

		switch frameType {
		case FramePSStart, FramePSNext:
			if err := c.handlePairSetup(dict); err != nil {
				log.Printf("[%s] pair-setup error: %v", c.conn.RemoteAddr(), err)
				return
			}
		case FramePVStart, FramePVNext:
			if err := c.handlePairVerify(dict); err != nil {
				log.Printf("[%s] pair-verify error: %v", c.conn.RemoteAddr(), err)
				return
			}
		case FrameEOPACK, FrameUOPACK, FramePOPACK:
			c.handleOPACKMessage(dict)
		default:
			log.Printf("[%s] unhandled frameType=%d dict=%v", c.conn.RemoteAddr(), frameType, dict)
		}
	}
}

// --- HAP Pair-Setup (M1-M6) ---

func (c *CompanionConn) handlePairSetup(dict map[string]interface{}) error {
	pd, ok := dict["_pd"].([]byte)
	if !ok {
		return fmt.Errorf("missing _pd in pair-setup")
	}
	tlv, err := ReadTLV8(pd)
	if err != nil {
		return err
	}
	seq := tlv[TLVSeqNo]
	if len(seq) == 0 {
		return fmt.Errorf("missing SeqNo in pair-setup")
	}

	switch seq[0] {
	case 1:
		pin := generatePIN()
		log.Printf("[%s] Pair-Setup M1 -> generated PIN %s", c.conn.RemoteAddr(), pin)
		srp, err := NewSRPServer("Pair-Setup", pin)
		if err != nil {
			return err
		}
		c.srp = srp
		c.pinVisible = true
		bridgeShowPIN(pin)

		respTLV := WriteTLV8(
			TLVItem{Tag: TLVSeqNo, Value: []byte{0x02}},
			TLVItem{Tag: TLVSalt, Value: srp.Salt()},
			TLVItem{Tag: TLVPublicKey, Value: srp.PublicKey()},
			TLVItem{Tag: TLVReserved27, Value: []byte{0x01}},
		)
		return c.sendFrame(FramePSNext, map[string]interface{}{
			"_pd":   respTLV,
			"_pwTy": 1,
		})

	case 3:
		if c.srp == nil {
			return fmt.Errorf("unexpected M3 without M1")
		}
		clientPub := tlv[TLVPublicKey]
		clientProof := tlv[TLVProof]
		if err := c.srp.ProcessClient(clientPub, clientProof); err != nil {
			log.Printf("[%s] Pair-Setup M3 auth failed: %v", c.conn.RemoteAddr(), err)
			errTLV := WriteTLV8(
				TLVItem{Tag: TLVSeqNo, Value: []byte{0x04}},
				TLVItem{Tag: TLVError, Value: []byte{HAPErrAuthentication}},
			)
			_ = c.sendFrame(FramePSNext, map[string]interface{}{"_pd": errTLV})
			return nil
		}
		log.Printf("[%s] Pair-Setup M3 verified!", c.conn.RemoteAddr())
		respTLV := WriteTLV8(
			TLVItem{Tag: TLVSeqNo, Value: []byte{0x04}},
			TLVItem{Tag: TLVProof, Value: c.srp.ServerProof()},
		)
		return c.sendFrame(FramePSNext, map[string]interface{}{"_pd": respTLV})

	case 5:
		if c.srp == nil || len(c.srp.SessionKey()) == 0 {
			return fmt.Errorf("unexpected M5 without verified SRP")
		}
		sessionKey, err := hkdfSHA512(c.srp.SessionKey(), "Pair-Setup-Encrypt-Salt", "Pair-Setup-Encrypt-Info")
		if err != nil {
			return err
		}
		plainM5, err := hapDecrypt(sessionKey, "PS-Msg05", tlv[TLVEncryptedData])
		if err != nil {
			return fmt.Errorf("M5 decrypt failed: %v", err)
		}
		m5TLV, err := ReadTLV8(plainM5)
		if err != nil {
			return err
		}
		clientID := string(m5TLV[TLVIdentifier])
		clientPub := m5TLV[TLVPublicKey]
		log.Printf("[%s] Pair-Setup M5 clientID=%q pubLen=%d", c.conn.RemoteAddr(), clientID, len(clientPub))
		if clientID != "" && len(clientPub) == ed25519.PublicKeySize {
			c.state.saveClient(clientID, clientPub)
		}

		accDeviceX, err := hkdfSHA512(c.srp.SessionKey(), "Pair-Setup-Accessory-Sign-Salt", "Pair-Setup-Accessory-Sign-Info")
		if err != nil {
			return err
		}
		serverIDBytes := []byte(c.state.id.ServerID)
		var signMsg []byte
		signMsg = append(signMsg, accDeviceX...)
		signMsg = append(signMsg, serverIDBytes...)
		signMsg = append(signMsg, c.state.pubKey...)
		sig := ed25519.Sign(c.state.signKey, signMsg)

		otherInfo, _ := OPACKPack(map[string]interface{}{
			"altIRK":    c.state.altIRK,
			"accountID": c.state.id.AccountID,
			"model":     "AppleTV6,2",
			"wifiMAC":   c.state.macBytes,
			"name":      c.state.id.DeviceName,
			"mac":       c.state.macBytes,
		})

		innerM6 := WriteTLV8(
			TLVItem{Tag: TLVIdentifier, Value: serverIDBytes},
			TLVItem{Tag: TLVPublicKey, Value: c.state.pubKey},
			TLVItem{Tag: TLVSignature, Value: sig},
			TLVItem{Tag: TLVInfo, Value: otherInfo},
		)
		encM6, err := hapEncrypt(sessionKey, "PS-Msg06", innerM6)
		if err != nil {
			return err
		}
		respTLV := WriteTLV8(
			TLVItem{Tag: TLVSeqNo, Value: []byte{0x06}},
			TLVItem{Tag: TLVEncryptedData, Value: encM6},
		)
		if c.pinVisible {
			bridgeHidePIN()
			c.pinVisible = false
		}
		if err := c.sendFrame(FramePSNext, map[string]interface{}{"_pd": respTLV}); err != nil {
			return err
		}

		// iOS immediately switches to encrypted OPACK on the same TCP connection after Pair-Setup M6,
		// deriving transport keys from the SRP session key with the same HKDF labels as Pair-Verify.
		psOutKey, err := hkdfSHA512(c.srp.SessionKey(), "", "ServerEncrypt-main")
		if err != nil {
			return err
		}
		psInKey, err := hkdfSHA512(c.srp.SessionKey(), "", "ClientEncrypt-main")
		if err != nil {
			return err
		}
		outC, err := chacha20poly1305.New(psOutKey)
		if err != nil {
			return err
		}
		inC, err := chacha20poly1305.New(psInKey)
		if err != nil {
			return err
		}
		c.outCipher = outC
		c.inCipher = inC
		c.outCounter = 0
		c.inCounter = 0
		c.encrypted = true
		log.Printf("[%s] Pair-Setup M6 sent -> pairing complete, transport encryption ENABLED!", c.conn.RemoteAddr())
		return nil

	default:
		return fmt.Errorf("unexpected pair-setup seq %d", seq[0])
	}
}

// --- HAP Pair-Verify (M1-M4) ---

func (c *CompanionConn) handlePairVerify(dict map[string]interface{}) error {
	pd, ok := dict["_pd"].([]byte)
	if !ok {
		return fmt.Errorf("missing _pd in pair-verify")
	}
	tlv, err := ReadTLV8(pd)
	if err != nil {
		return err
	}
	seq := tlv[TLVSeqNo]
	if len(seq) == 0 {
		return fmt.Errorf("missing SeqNo in pair-verify")
	}

	switch seq[0] {
	case 1:
		clientPub := tlv[TLVPublicKey]
		if len(clientPub) != 32 {
			return fmt.Errorf("invalid client X25519 pubkey len %d", len(clientPub))
		}
		serverPriv := make([]byte, 32)
		if _, err := rand.Read(serverPriv); err != nil {
			return err
		}
		serverPub, err := curve25519.X25519(serverPriv, curve25519.Basepoint)
		if err != nil {
			return err
		}
		shared, err := curve25519.X25519(serverPriv, clientPub)
		if err != nil {
			return err
		}
		sessionKey, err := hkdfSHA512(shared, "Pair-Verify-Encrypt-Salt", "Pair-Verify-Encrypt-Info")
		if err != nil {
			return err
		}

		serverIDBytes := []byte(c.state.id.ServerID)
		var info []byte
		info = append(info, serverPub...)
		info = append(info, serverIDBytes...)
		info = append(info, clientPub...)
		sig := ed25519.Sign(c.state.signKey, info)

		innerM2 := WriteTLV8(
			TLVItem{Tag: TLVIdentifier, Value: serverIDBytes},
			TLVItem{Tag: TLVSignature, Value: sig},
		)
		encM2, err := hapEncrypt(sessionKey, "PV-Msg02", innerM2)
		if err != nil {
			return err
		}

		c.pvShared = shared
		c.pvServerPub = serverPub
		c.pvClientPub = clientPub
		c.pvSessionKey = sessionKey
		c.pvOutKey, err = hkdfSHA512(shared, "", "ServerEncrypt-main")
		if err != nil {
			return err
		}
		c.pvInKey, err = hkdfSHA512(shared, "", "ClientEncrypt-main")
		if err != nil {
			return err
		}

		respTLV := WriteTLV8(
			TLVItem{Tag: TLVSeqNo, Value: []byte{0x02}},
			TLVItem{Tag: TLVPublicKey, Value: serverPub},
			TLVItem{Tag: TLVEncryptedData, Value: encM2},
		)
		log.Printf("[%s] Pair-Verify M1 -> sent M2", c.conn.RemoteAddr())
		return c.sendFrame(FramePVNext, map[string]interface{}{"_pd": respTLV})

	case 3:
		if len(c.pvSessionKey) == 0 {
			return fmt.Errorf("unexpected PV M3 without M1")
		}
		plainM3, err := hapDecrypt(c.pvSessionKey, "PV-Msg03", tlv[TLVEncryptedData])
		if err != nil {
			log.Printf("[%s] Pair-Verify M3 decrypt failed: %v", c.conn.RemoteAddr(), err)
			errTLV := WriteTLV8(
				TLVItem{Tag: TLVSeqNo, Value: []byte{0x04}},
				TLVItem{Tag: TLVError, Value: []byte{HAPErrAuthentication}},
			)
			_ = c.sendFrame(FramePVNext, map[string]interface{}{"_pd": errTLV})
			return nil
		}
		m3TLV, err := ReadTLV8(plainM3)
		if err != nil {
			return err
		}
		clientID := string(m3TLV[TLVIdentifier])
		clientSig := m3TLV[TLVSignature]
		if pub, ok := c.state.lookupClient(clientID); ok {
			var verifyMsg []byte
			verifyMsg = append(verifyMsg, c.pvClientPub...)
			verifyMsg = append(verifyMsg, []byte(clientID)...)
			verifyMsg = append(verifyMsg, c.pvServerPub...)
			if !ed25519.Verify(pub, verifyMsg, clientSig) {
				log.Printf("[%s] Pair-Verify M3 bad signature for %s", c.conn.RemoteAddr(), clientID)
				errTLV := WriteTLV8(
					TLVItem{Tag: TLVSeqNo, Value: []byte{0x04}},
					TLVItem{Tag: TLVError, Value: []byte{HAPErrAuthentication}},
				)
				_ = c.sendFrame(FramePVNext, map[string]interface{}{"_pd": errTLV})
				return nil
			}
			log.Printf("[%s] Pair-Verify M3 verified known client %s!", c.conn.RemoteAddr(), clientID)
		} else {
			log.Printf("[%s] Pair-Verify M3 unknown client %q -> rejecting so iOS runs Pair-Setup", c.conn.RemoteAddr(), clientID)
			errTLV := WriteTLV8(
				TLVItem{Tag: TLVSeqNo, Value: []byte{0x04}},
				TLVItem{Tag: TLVError, Value: []byte{HAPErrAuthentication}},
			)
			_ = c.sendFrame(FramePVNext, map[string]interface{}{"_pd": errTLV})
			return nil
		}

		// Send M4 unencrypted, then enable ChaCha20-Poly1305 transport encryption!
		respTLV := WriteTLV8(TLVItem{Tag: TLVSeqNo, Value: []byte{0x04}})
		if err := c.sendFrame(FramePVNext, map[string]interface{}{"_pd": respTLV}); err != nil {
			return err
		}

		outC, err := chacha20poly1305.New(c.pvOutKey)
		if err != nil {
			return err
		}
		inC, err := chacha20poly1305.New(c.pvInKey)
		if err != nil {
			return err
		}
		c.outCipher = outC
		c.inCipher = inC
		c.outCounter = 0
		c.inCounter = 0
		c.encrypted = true
		log.Printf("[%s] Pair-Verify M4 sent -> transport encryption ENABLED", c.conn.RemoteAddr())
		return nil

	default:
		return fmt.Errorf("unexpected pair-verify seq %d", seq[0])
	}
}

// --- Encrypted OPACK RPC Handlers ---

func asInt64(v interface{}) int64 {
	switch n := v.(type) {
	case int64:
		return n
	case int:
		return int64(n)
	case uint64:
		return int64(n)
	case float64:
		return int64(n)
	}
	return 0
}

func asFloat64(v interface{}) float64 {
	switch n := v.(type) {
	case float64:
		return n
	case int64:
		return float64(n)
	case int:
		return float64(n)
	}
	return 0
}

func (c *CompanionConn) sendResponse(req map[string]interface{}, content map[string]interface{}) {
	if asInt64(req["_t"]) != 2 {
		return
	}
	if content == nil {
		content = map[string]interface{}{}
	}
	resp := map[string]interface{}{
		"_i": req["_i"],
		"_x": req["_x"],
		"_t": 3,
		"_c": content,
	}
	if err := c.sendFrame(FrameEOPACK, resp); err != nil {
		log.Printf("[%s] sendResponse(%v) error: %v", c.conn.RemoteAddr(), req["_i"], err)
	} else if req["_i"] == "_systemInfo" {
		log.Printf("[%s] sent _systemInfo response (_x=%v)", c.conn.RemoteAddr(), req["_x"])
	}
}

func (c *CompanionConn) sendError(req map[string]interface{}, message string, code int) {
	if asInt64(req["_t"]) != 2 {
		return
	}
	resp := map[string]interface{}{
		"_i":  req["_i"],
		"_x":  req["_x"],
		"_t":  3,
		"_ec": code,
		"_ed": "RPErrorDomain",
		"_em": message,
	}
	if err := c.sendFrame(FrameEOPACK, resp); err != nil {
		log.Printf("[%s] sendResponse(%v) error: %v", c.conn.RemoteAddr(), req["_i"], err)
	} else if req["_i"] == "_systemInfo" {
		log.Printf("[%s] sent _systemInfo response (_x=%v)", c.conn.RemoteAddr(), req["_x"])
	}
}

func (c *CompanionConn) sendEvent(id string, xid interface{}, content map[string]interface{}) {
	ev := map[string]interface{}{
		"_i": id,
		"_x": xid,
		"_t": 1,
		"_c": content,
	}
	_ = c.sendFrame(FrameEOPACK, ev)
}

func (c *CompanionConn) handleOPACKMessage(msg map[string]interface{}) {
	id, _ := msg["_i"].(string)
	msgType := asInt64(msg["_t"])
	content, _ := msg["_c"].(map[string]interface{})
	if content == nil {
		content = map[string]interface{}{}
	}

	if id == "" {
		if _, hasOS := content["_osV"]; hasOS {
			id = "_systemInfo"
			msg["_i"] = "_systemInfo"
		} else if _, hasModel := content["model"]; hasModel {
			id = "_systemInfo"
			msg["_i"] = "_systemInfo"
		}
	}

	if id != "_hidT" && id != "_systemInfo" {
		log.Printf("[%s] RPC _i=%q _t=%d _x=%v(%T) _c=%v", c.conn.RemoteAddr(), id, msgType, msg["_x"], msg["_x"], content)
	} else if id == "_systemInfo" {
		log.Printf("[%s] RPC _i=\"_systemInfo\" _t=%d _x=%v(%T) model=%v name=%v osV=%v",
			c.conn.RemoteAddr(), msgType, msg["_x"], msg["_x"], content["model"], content["name"], content["_osV"])
	}

	switch id {
	case "_systemInfo":
		c.sendResponse(msg, map[string]interface{}{
			"model": "AppleTV6,2",
			"name":  c.state.id.DeviceName,
			"_sv":   "300.66",
			"_stA":  []interface{}{"com.apple.tvremoteservices"},
		})

	case "_sessionStart":
		c.clientSID = asInt64(content["_sid"])
		c.sendResponse(msg, map[string]interface{}{
			"_sid": 5555,
		})

	case "_sessionStop":
		c.clientSID = 0
		c.sendResponse(msg, map[string]interface{}{})

	case "TVRCSessionStart", "tvrcSessionStart":
		c.sendResponse(msg, map[string]interface{}{
			"ProtocolVersionKey": "1.0",
		})

	case "TVRCSessionStop":
		c.sendResponse(msg, map[string]interface{}{})

	case "_interest":
		if regs, ok := content["_regEvents"].([]interface{}); ok {
			for _, r := range regs {
				if rs, ok := r.(string); ok && rs == "_iMC" {
					// Media control flags: Play|Pause|Next|Prev|FF|RW|SkipFwd|SkipBack
					c.sendEvent("_iMC", msg["_x"], map[string]interface{}{
						"_mcF": 0x063F,
					})
				}
			}
		}
		c.sendResponse(msg, map[string]interface{}{})

	case "FetchAttentionState":
		c.sendResponse(msg, map[string]interface{}{
			"state": 3, // Awake
		})

	case "FetchLaunchableApplicationsEvent":
		c.sendResponse(msg, map[string]interface{}{
			"com.custom.atv.jellyfin": "Jellyfin",
		})

	case "_hidC":
		c.handleHidButton(msg, content)

	case "_touchStart":
		c.touchDown = false
		c.touchMoved = false
		c.sendResponse(msg, map[string]interface{}{
			"_i": 1,
		})

	case "_touchStop":
		c.touchDown = false
		c.touchMoved = false
		c.sendResponse(msg, map[string]interface{}{})

	case "_hidT":
		c.handleHidTouch(content)

	case "_mcc":
		c.handleMediaControl(msg, content)

	case "_tiStart":
		resp := c.state.registerRTIClient(c)
		c.sendResponse(msg, resp)

	case "_tiStop":
		c.state.unregisterRTIClient(c)
		c.sendResponse(msg, map[string]interface{}{})

	case "_tiC":
		if tiD, ok := content["_tiD"].([]byte); ok {
			op, err := ParseRTITextOp(tiD)
			if err != nil {
				log.Printf("[%s] _tiC parse error: %v", c.conn.RemoteAddr(), err)
			} else {
				log.Printf("[%s] _tiC op: insert=%q del=%d assert=%v(%q) submit=%v",
					c.conn.RemoteAddr(), op.InsertionText, op.BackwardDeleteCount, op.HasTextToAssert, op.TextToAssert, op.ShouldSubmit)
				if op.HasTextToAssert {
					sendBridgeCmd(map[string]interface{}{"cmd": "text_set", "text": op.TextToAssert})
				}
				if op.BackwardDeleteCount > 0 {
					sendBridgeCmd(map[string]interface{}{"cmd": "text_delete", "count": op.BackwardDeleteCount})
				}
				if op.InsertionText != "" {
					sendBridgeCmd(map[string]interface{}{"cmd": "text_insert", "text": op.InsertionText})
				}
				if op.ShouldSubmit {
					sendBridgeCmd(map[string]interface{}{"cmd": "text_submit"})
				}
			}
		}
		c.sendResponse(msg, map[string]interface{}{})

	default:
		if msgType == 2 {
			log.Printf("[%s] Unsupported RPC %q -> returning error 58822", c.conn.RemoteAddr(), id)
			c.sendError(msg, "No request handler", 58822)
		}
	}
}

func (c *CompanionConn) handleHidButton(msg, content map[string]interface{}) {
	btnState := asInt64(content["_hBtS"]) // 1=Down, 2=Up
	btnCode := asInt64(content["_hidC"])

	action := 0
	switch btnCode {
	case HidUp:
		action = BRActionUp
	case HidDown:
		action = BRActionDown
	case HidLeft:
		action = BRActionLeft
	case HidRight:
		action = BRActionRight
	case HidMenu:
		action = BRActionMenu
	case HidSelect:
		action = BRActionSelect
	case HidHome:
		action = BRActionMenuHold
	case HidPlayPause:
		action = BRActionPlayNew
	}

	if action != 0 {
		switch btnCode {
		case HidUp, HidDown, HidLeft, HidRight:
			val := 0
			if btnState == 1 {
				val = 1
			}
			log.Printf("[%s] HID arrow=%d state=%d -> BREvent(%d, %d)", c.conn.RemoteAddr(), btnCode, btnState, action, val)
			bridgeKey(action, val)
		default:
			if btnState == 1 {
				log.Printf("[%s] HID button=%d DOWN -> BREvent(%d, 1)", c.conn.RemoteAddr(), btnCode, action)
				go bridgeKeyTap(action)
			}
		}
	}
	c.sendResponse(msg, map[string]interface{}{})
}

func (c *CompanionConn) handleHidTouch(content map[string]interface{}) {
	phase := asInt64(content["_tPh"])
	cx := asFloat64(content["_cx"])
	cy := asFloat64(content["_cy"])

	const swipeThreshold = 180.0

	switch phase {
	case 1: // Press / Touch began
		c.touchDown = true
		c.touchMoved = false
		c.touchStartX = cx
		c.touchStartY = cy
	case 2, 3: // Hold / Move
		if !c.touchDown {
			c.touchDown = true
			c.touchMoved = false
			c.touchStartX = cx
			c.touchStartY = cy
			return
		}
		if c.touchMoved {
			return
		}
		dx := cx - c.touchStartX
		dy := cy - c.touchStartY
		if math.Abs(dx) >= swipeThreshold || math.Abs(dy) >= swipeThreshold {
			c.touchMoved = true
			if math.Abs(dx) > math.Abs(dy) {
				if dx > 0 {
					go bridgeKeyTap(BRActionRight)
				} else {
					go bridgeKeyTap(BRActionLeft)
				}
			} else {
				if dy > 0 {
					go bridgeKeyTap(BRActionDown)
				} else {
					go bridgeKeyTap(BRActionUp)
				}
			}
		}
	case 4: // Release
		c.touchDown = false
		c.touchMoved = false
	case 5: // Click — handled by _hidC(Select), ignore here to prevent double-clicks
		c.touchDown = false
		c.touchMoved = false
	}
}

func (c *CompanionConn) handleMediaControl(msg, content map[string]interface{}) {
	mcc := asInt64(content["_mcc"])
	switch mcc {
	case 1, 2: // Play / Pause
		go bridgeKeyTap(BRActionPlayNew)
	case 3: // NextTrack
		go bridgeKeyTap(BRActionSkipFwd)
	case 4: // PreviousTrack
		go bridgeKeyTap(BRActionSkipBack)
	case 7: // SkipBy
		skp := asFloat64(content["_skpS"])
		if skp > 0 {
			go bridgeKeyTap(BRActionRight)
		} else if skp < 0 {
			go bridgeKeyTap(BRActionLeft)
		}
	}
	c.sendResponse(msg, map[string]interface{}{})
}

func main() {
	log.SetFlags(log.LstdFlags | log.Lmicroseconds)

	_ = filepath.Clean(configDir)
	state, err := loadOrCreateState()
	if err != nil {
		log.Fatalf("Failed to initialize identity: %v", err)
	}

	go startEventsServer(state)

	ln, err := net.Listen("tcp", listenAddr)
	if err != nil {
		log.Fatalf("Failed to listen on %s: %v", listenAddr, err)
	}
	log.Printf("atv-remote Companion Link daemon listening on %s", listenAddr)

	for {
		conn, err := ln.Accept()
		if err != nil {
			log.Printf("Accept error: %v", err)
			time.Sleep(100 * time.Millisecond)
			continue
		}
		cc := &CompanionConn{
			state: state,
			conn:  conn,
		}
		go cc.serve()
	}
}
