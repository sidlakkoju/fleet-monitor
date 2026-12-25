// fleet-agent serves live system metrics to the Fleet Monitor app over
// Tailscale. It does no work until a client connects.
package main

import (
	"errors"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"time"
)

var version = "dev" // set with -ldflags "-X main.version=..."

func main() {
	log.SetFlags(0) // journald and launchd add their own timestamps
	home, _ := os.UserHomeDir()
	tokenFile := flag.String("token-file", filepath.Join(home, ".config/fleet-monitor/token"), "bearer token file, mode 600")
	port := flag.Int("port", 9977, "TCP port on the Tailscale address")
	loopback := flag.Bool("loopback", false, "listen on 127.0.0.1 instead, for development")
	showVersion := flag.Bool("version", false, "print the version and exit")
	pair := flag.Bool("pair", false, "print a QR code that adds this machine to the app; it contains the token")
	pairCode := flag.Bool("pair-code", false, "print a one-time setup code to paste into the app, valid for 10 minutes; it does not contain the token")
	flag.Parse()
	if *showVersion {
		fmt.Println(version)
		return
	}

	token, err := loadToken(*tokenFile)
	if err != nil {
		log.Fatal(err)
	}
	store := newPairStore(*tokenFile)
	if *pair || *pairCode {
		if err := printPairing(store, *port, token, *pair); err != nil {
			log.Fatal(err)
		}
		return
	}
	col, err := NewCollector()
	if err != nil {
		log.Fatal(err)
	}
	ln := listen(*port, *loopback)
	log.Printf("fleet-agent %s listening on %s, idle until a client connects", version, ln.Addr())
	srv := &http.Server{
		Handler:           Handler(NewHub(col), token, pairHandler(store, machineName(), token)),
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    8 << 10,
	}
	log.Fatal(srv.Serve(ln))
}

func machineName() string {
	host, _ := os.Hostname()
	name, _, _ := strings.Cut(host, ".")
	return name
}

// printPairing writes the setup code alone to stdout when qr is false, so
// scripts can pass it on. Hints and errors go to stderr.
func printPairing(store *pairStore, port int, token string, qr bool) error {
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
	name := machineName()
	if qr {
		if err := printQR(os.Stdout, pairLink(name, ip, port, token)); err != nil {
			return err
		}
		fmt.Printf("Scan this in Fleety to add %s. The QR code contains the token: do not send a picture of it.\n\n", name)
		fmt.Println("Or paste this setup code. It works once, within 10 minutes, and is safe to send to yourself:")
	}
	fmt.Println(setupCode(name, ip, port, secret))
	if !qr {
		log.Print("Works once, within 10 minutes. It replaces any earlier setup code.")
	}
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
