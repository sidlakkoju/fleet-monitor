// fleet-agent serves live system metrics to the Fleet Monitor app over
// Tailscale and keeps a small log of power and usage. Live sampling runs only
// while a client is connected; the log takes one reading every 15 seconds. If the
// user turned it on, it also reads the limits of their AI plans.
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/signal"
	"path/filepath"
	"runtime/debug"
	"strings"
	"syscall"
	"time"
)

const maxLogSize = 1 << 20

var version = "dev" // set with -ldflags "-X main.version=..."

func main() {
	log.SetFlags(0) // journald and launchd add their own timestamps
	home, _ := os.UserHomeDir()
	tokenFile := flag.String("token-file", filepath.Join(home, ".config/fleet-monitor/token"), "bearer token file, mode 600")
	port := flag.Int("port", 9977, "TCP port on the Tailscale address")
	loopback := flag.Bool("loopback", false, "listen on 127.0.0.1 instead, for development")
	showVersion := flag.Bool("version", false, "print the version and exit")
	pair := flag.Bool("pair", false, "like -pair-code, with a QR code to scan")
	pairCode := flag.Bool("pair-code", false, "print a one-time setup code to paste into the app, valid for 10 minutes")
	historyDir := flag.String("history-dir", filepath.Join(home, ".local/share/fleet-monitor"), "where the power and usage log is kept")
	aiUsage := flag.String("ai-usage", "", "on or off: whether to read the limits of your AI plans, using the logins on this machine")
	local := flag.Bool("local", false, "serve this machine's metrics to the desktop app over stdin and stdout, without a token or a port")
	setupAction := flag.String("setup", "", "used by the desktop apps: status, monitoring-on, monitoring-off, ai-on, ai-off, access or pair; prints JSON")
	createToken := flag.Bool("create-token", false, "make the token file first if there is none")
	logFile := flag.String("log-file", "", "add the log to this file instead of stderr; ~/ is the home folder")
	flag.Parse()
	if *showVersion {
		fmt.Println(version)
		return
	}
	if *aiUsage != "" {
		if err := setAIUsage(filepath.Dir(*tokenFile), *aiUsage); err != nil {
			log.Fatal(err)
		}
		return
	}

	if *setupAction != "" {
		if err := newSetup(home, *tokenFile, *port).do(*setupAction, os.Stdout); err != nil {
			log.Fatal(err)
		}
		return
	}
	if *local {
		if err := runLocal(home, *tokenFile, *historyDir, *port); err != nil {
			log.Fatal(err)
		}
		return
	}

	if *logFile != "" {
		if err := logTo(expandHome(*logFile, home)); err != nil {
			log.Fatal(err)
		}
	}
	if *createToken {
		if err := ensureToken(*tokenFile); err != nil {
			log.Fatal(err)
		}
	}
	token, err := loadToken(*tokenFile)
	if err != nil {
		log.Fatal(err)
	}
	store := newPairStore(*tokenFile)
	if *pair || *pairCode {
		if err := printPairing(store, *port, *pair); err != nil {
			log.Fatal(err)
		}
		return
	}
	col, err := NewCollector()
	if err != nil {
		log.Fatal(err)
	}
	history, err := NewRecorder(NewMeter(), *historyDir)
	if err != nil {
		log.Fatal(err)
	}
	go history.Run()
	ai := NewAICollector(home, filepath.Dir(*tokenFile), *historyDir)
	go ai.Run()
	tokens := NewTokenCounter(home, filepath.Dir(*tokenFile), *historyDir)
	go tokens.Run()
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	go func() {
		<-stop
		history.Close()
		os.Exit(0)
	}()
	ln := listen(*port, *loopback)
	log.Printf("fleet-agent %s listening on %s", version, ln.Addr())
	srv := &http.Server{
		Handler:           Handler(NewHub(energyCollector{col, history}), token, pairHandler(store, machineName(), token), shareHandler(store, machineName()), history, ai, tokens),
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    8 << 10,
	}
	log.Fatal(srv.Serve(ln))
}

func expandHome(path, home string) string {
	if rest, ok := strings.CutPrefix(path, "~/"); ok {
		return filepath.Join(home, rest)
	}
	return path
}

func logTo(path string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	if st, err := f.Stat(); err == nil && st.Size() > maxLogSize {
		f.Truncate(0)
	}
	log.SetOutput(f)
	log.SetFlags(log.LstdFlags)
	return debug.SetCrashOutput(f, debug.CrashOptions{})
}

func runLocal(home, tokenFile, historyDir string, port int) error {
	version = ""
	log.SetOutput(io.Discard)
	col, err := NewCollector()
	if err != nil {
		return err
	}
	agent := newInstalledAgent(tokenFile, func() (netip.AddrPort, error) {
		ip, err := tailscaleIP()
		return netip.AddrPortFrom(ip, uint16(port)), err
	})
	history := &Recorder{meter: NewMeter(), dir: historyDir}
	hub := NewHub(&localEnergy{Collector: col, agent: agent, history: history})
	tokens := localTokens(home, filepath.Dir(tokenFile), filepath.Join(home, ".local/share/fleety"))
	return serveLocal(os.Stdin, os.Stdout, hub, localAPI(hub, agent, history, tokens))
}

func machineName() string {
	host, _ := os.Hostname()
	name, _, _ := strings.Cut(host, ".")
	return name
}

// printPairing makes a setup code and prints it, below a QR code of the same
// link when qr is true. The code alone goes to stdout, so scripts can pass it
// on; hints and errors go to stderr.
func printPairing(store *pairStore, port int, qr bool) error {
	ip, err := tailscaleIP()
	if err != nil {
		return err
	}
	// A code is useless if the agent that has to accept it is not running.
	addr := netip.AddrPortFrom(ip, uint16(port)).String()
	c, err := net.DialTimeout("tcp", addr, 3*time.Second)
	if err != nil {
		return fmt.Errorf("the agent is not answering on %s, so a setup code would not work: %w", addr, err)
	}
	c.Close()
	secret, err := store.create()
	if err != nil {
		return err
	}
	code := setupCode(machineName(), ip, port, secret)
	if qr {
		if err := printQR(os.Stdout, code); err != nil {
			return err
		}
		log.Print("Scan this in Fleety, or paste the setup code:")
	}
	fmt.Println(code)
	log.Print("Works once, within 10 minutes. It replaces any earlier setup code.")
	return nil
}

func loadToken(path string) (string, error) {
	st, err := os.Stat(path)
	if errors.Is(err, fs.ErrNotExist) {
		return "", fmt.Errorf("no token at %s; run the install script", path)
	} else if err != nil {
		return "", err
	}
	if st.Mode().Perm()&0o077 != 0 {
		return "", fmt.Errorf("%s is readable by others; run chmod 600 on it", path)
	}
	b, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	t := cleanToken(b)
	if len(t) < 32 {
		return "", fmt.Errorf("the token in %s is shorter than 32 characters", path)
	}
	return t, nil
}

// listen binds the Tailscale address only. At login Tailscale may not be up
// yet, so it retries with a growing delay. Once bound it never polls.
func listen(port int, loopback bool) net.Listener {
	delay := time.Second
	for {
		ip, err := netip.MustParseAddr("127.0.0.1"), error(nil)
		if !loopback {
			ip, err = tailscaleIP()
		}
		if err == nil {
			var ln net.Listener
			if ln, err = net.Listen("tcp", netip.AddrPortFrom(ip, uint16(port)).String()); err == nil {
				return ln
			}
		}
		log.Printf("waiting to listen: %v", err)
		time.Sleep(delay)
		delay = min(delay*2, time.Minute)
	}
}

var tailnet = netip.MustParsePrefix("100.64.0.0/10")

func tailscaleIP() (netip.Addr, error) {
	ifs, err := net.Interfaces()
	if err != nil {
		return netip.Addr{}, err
	}
	for _, i := range ifs {
		// tailscale0 on Linux, utunN on macOS. The range is shared with some
		// carriers' NAT, so the interface name has to match too.
		if !strings.HasPrefix(i.Name, "tailscale") && !strings.HasPrefix(i.Name, "utun") {
			continue
		}
		addrs, _ := i.Addrs()
		for _, a := range addrs {
			p, err := netip.ParsePrefix(a.String())
			if err == nil && tailnet.Contains(p.Addr()) {
				return p.Addr(), nil
			}
		}
	}
	return netip.Addr{}, errors.New("no Tailscale address on this machine yet")
}
