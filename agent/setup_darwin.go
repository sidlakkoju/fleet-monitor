package main

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

const scriptLabel = "com.sidlakkoju.fleet-agent"

func (s *setup) scriptPlist() string {
	return filepath.Join(s.home, "Library/LaunchAgents", scriptLabel+".plist")
}

func (s *setup) scriptProgram() string { return filepath.Join(s.home, ".local/bin/fleet-agent") }

func (s *setup) monitoring() SetupMonitoring {
	m := SetupMonitoring{Supported: true}
	if !exists(s.scriptPlist()) {
		return m
	}
	_, err := s.run("/bin/launchctl", "print", fmt.Sprintf("gui/%d/%s", os.Getuid(), scriptLabel))
	m.On = err == nil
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
	domain := fmt.Sprintf("gui/%d/%s", os.Getuid(), scriptLabel)
	if _, err := s.run("/bin/launchctl", "print", domain); err == nil {
		if _, err := s.run("/bin/launchctl", "bootout", domain); err != nil {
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
	return exists("/Applications/Tailscale.app")
}
