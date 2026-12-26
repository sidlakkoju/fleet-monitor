package main

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

const (
	scriptLabel   = "com.sidlakkoju.fleet-agent"
	stopWait      = 20 * time.Second
	stopWaitCheck = 100 * time.Millisecond
)

func (s *setup) scriptPlist() string {
	return filepath.Join(s.home, "Library/LaunchAgents", scriptLabel+".plist")
}

func (s *setup) scriptProgram() string { return filepath.Join(s.home, ".local/bin/fleet-agent") }

func scriptService() string { return fmt.Sprintf("gui/%d/%s", os.Getuid(), scriptLabel) }

func (s *setup) scriptLoaded() bool {
	_, err := s.run("/bin/launchctl", "print", scriptService())
	return err == nil
}

func (s *setup) monitoring() SetupMonitoring {
	m := SetupMonitoring{Supported: true}
	if !exists(s.scriptPlist()) {
		return m
	}
	m.On = s.scriptLoaded()
	if text, err := s.run(s.scriptProgram(), "-version"); err == nil {
		m.Version = strings.TrimSpace(text)
	}
	return m
}

func (s *setup) install() error { return s.uninstall() }

func (s *setup) uninstall() error {
	if !exists(s.scriptPlist()) {
		return nil
	}
	if s.scriptLoaded() {
		_, err := s.run("/bin/launchctl", "bootout", scriptService())
		for end := time.Now().Add(stopWait); err == nil && s.scriptLoaded(); time.Sleep(stopWaitCheck) {
			if time.Now().After(end) {
				err = errors.New("it is still running")
			}
		}
		if err != nil && s.scriptLoaded() {
			return fmt.Errorf("launchd could not stop the agent: %w", err)
		}
	}
	for _, path := range []string{s.scriptPlist(), s.scriptProgram()} {
		if err := os.Remove(path); err != nil && !errors.Is(err, fs.ErrNotExist) {
			return err
		}
	}
	return nil
}

func (s *setup) access() string { return accessNotNeeded }

func (s *setup) grantAccess() error { return errNotSupported }

func hasTailscale() bool {
	if _, err := exec.LookPath("tailscale"); err == nil {
		return true
	}
	return slices.ContainsFunc([]string{"/Applications/Tailscale.app", "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale"}, exists)
}
