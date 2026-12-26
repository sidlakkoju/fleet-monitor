package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"time"
)

const (
	tailscaleMissing      = "missing"
	tailscaleDisconnected = "disconnected"
	tailscaleConnected    = "connected"

	accessNotNeeded = "not_needed"
	accessNeeded    = "needed"
	accessGranted   = "granted"

	setupWait = 6 * time.Second
)

var (
	errNotSupported = errors.New("not available on this system")
	errCancelled    = errors.New("cancelled")
)

type SetupStatus struct {
	V          int             `json:"v"`
	Version    string          `json:"version"`
	Tailscale  string          `json:"tailscale"`
	Monitoring SetupMonitoring `json:"monitoring"`
	AI         SetupAI         `json:"ai"`
	Access     string          `json:"access"`
	Pairing    *SetupPairing   `json:"pairing,omitempty"`
	Error      string          `json:"error,omitempty"`
}

type SetupPairing struct {
	Link string   `json:"link"`
	QR   []string `json:"qr"`
	Secs int      `json:"secs"`
}

type SetupMonitoring struct {
	Supported bool   `json:"supported"`
	On        bool   `json:"on"`
	Answers   bool   `json:"answers"`
	Version   string `json:"version,omitempty"`
	ByApp     bool   `json:"byApp"`
}

type SetupAI struct {
	On    bool     `json:"on"`
	Tools []string `json:"tools"`
}

type setup struct {
	home      string
	tokenFile string
	port      int
	run       func(name string, args ...string) (string, error)
}

func newSetup(home, tokenFile string, port int) *setup {
	return &setup{home: home, tokenFile: tokenFile, port: port, run: runQuietly}
}

func runQuietly(name string, args ...string) (string, error) {
	out, err := exec.Command(name, args...).Output()
	return string(out), err
}

func (s *setup) do(action string, out io.Writer) error {
	var err error
	var pairing *SetupPairing
	switch action {
	case "status":
	case "monitoring-on":
		if err = ensureToken(s.tokenFile); err == nil {
			err = s.install()
		}
		if err == nil {
			s.waitForAnswer()
		}
	case "monitoring-off":
		err = s.uninstall()
	case "ai-on":
		err = switchAIUsage(filepath.Dir(s.tokenFile), true)
	case "ai-off":
		err = switchAIUsage(filepath.Dir(s.tokenFile), false)
	case "access":
		err = s.grantAccess()
	case "pair":
		pairing, err = s.pair()
	default:
		return fmt.Errorf("unknown setup action %q", action)
	}
	status := s.status()
	status.Pairing = pairing
	if err != nil {
		status.Error = err.Error()
	}
	return json.NewEncoder(out).Encode(status)
}

func (s *setup) status() SetupStatus {
	status := SetupStatus{V: 1, Version: version, Tailscale: s.tailscale(), Monitoring: s.monitoring(), Access: s.access()}
	status.Monitoring.Answers = s.answers()
	status.AI = SetupAI{On: exists(aiSwitchFile(filepath.Dir(s.tokenFile))), Tools: aiTools(s.home)}
	return status
}

func (s *setup) pair() (*SetupPairing, error) {
	ip, err := tailscaleIP()
	if err != nil {
		return nil, err
	}
	if !s.answers() {
		return nil, errors.New("the agent is not answering, so a setup code would not work")
	}
	secret, err := newPairStore(s.tokenFile).create()
	if err != nil {
		return nil, err
	}
	link := setupCode(machineName(), ip, s.port, secret)
	rows, err := qrRows(link)
	if err != nil {
		return nil, err
	}
	return &SetupPairing{Link: link, QR: rows, Secs: int(codeLife / time.Second)}, nil
}

func (s *setup) tailscale() string {
	if _, err := tailscaleIP(); err == nil {
		return tailscaleConnected
	}
	if hasTailscale() {
		return tailscaleDisconnected
	}
	return tailscaleMissing
}

func (s *setup) answers() bool {
	ip, err := tailscaleIP()
	if err != nil {
		return false
	}
	client := &http.Client{Timeout: time.Second, Transport: &http.Transport{Proxy: nil, DisableKeepAlives: true}}
	res, err := client.Get("http://" + netip.AddrPortFrom(ip, uint16(s.port)).String() + "/v1/status")
	if err != nil {
		return false
	}
	res.Body.Close()
	return res.StatusCode == http.StatusUnauthorized
}

func (s *setup) waitForAnswer() {
	if s.tailscale() != tailscaleConnected {
		return
	}
	for end := time.Now().Add(setupWait); time.Now().Before(end) && !s.answers(); {
		time.Sleep(200 * time.Millisecond)
	}
}

func ensureToken(path string) error {
	if st, err := os.Stat(path); err == nil && st.Size() > 0 {
		return nil
	} else if err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	var b [32]byte
	rand.Read(b[:])
	return writeFile(path, []byte(hex.EncodeToString(b[:])), 0o600)
}

func writeFile(path string, data []byte, mode fs.FileMode) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".new-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(data)
	if err = errors.Join(err, tmp.Chmod(mode), tmp.Close()); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}

func aiTools(home string) []string {
	tools := []string{}
	for _, p := range aiProviders(home) {
		found := false
		if p.id == "claude" && runtime.GOOS == "darwin" {
			found = exists(filepath.Join(home, ".claude.json"))
		} else {
			_, err := p.login()
			found = err == nil
		}
		if found {
			tools = append(tools, p.name)
		}
	}
	return tools
}

func exists(path string) bool {
	_, err := os.Stat(path)
	return err == nil
}
