package main

import (
	_ "embed"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"regexp"
	"strings"
)

const (
	agentUnit = "fleet-agent.service"
	unitMark  = "# Installed by the Fleety app\n"
)

//go:embed setup_access.sh
var accessScript string

//go:embed setup_unit.service
var unitText string

var plainName = regexp.MustCompile(`^[A-Za-z0-9_][A-Za-z0-9_.@-]*$`)

func (s *setup) programPath() string { return filepath.Join(s.home, ".local/bin/fleet-agent") }

func (s *setup) unitPath() string {
	config := os.Getenv("XDG_CONFIG_HOME")
	if config == "" {
		config = filepath.Join(s.home, ".config")
	}
	return filepath.Join(config, "systemd/user", agentUnit)
}

func (s *setup) monitoring() SetupMonitoring {
	m := SetupMonitoring{}
	if _, err := s.run("systemctl", "--user", "show-environment"); err == nil {
		m.Supported = true
	}
	unit, err := os.ReadFile(s.unitPath())
	if err != nil {
		return m
	}
	m.ByApp = strings.HasPrefix(string(unit), unitMark)
	_, err = s.run("systemctl", "--user", "is-active", "--quiet", agentUnit)
	m.On = err == nil
	if text, err := s.run(s.programPath(), "-version"); err == nil {
		m.Version = strings.TrimSpace(text)
	}
	return m
}

func (s *setup) install() error {
	self, err := os.Executable()
	if err != nil {
		return err
	}
	program, err := os.ReadFile(self)
	if err != nil {
		return err
	}
	if err := writeFile(s.programPath(), program, 0o755); err != nil {
		return err
	}
	if err := writeFile(s.unitPath(), []byte(unitMark+unitText), 0o644); err != nil {
		return err
	}
	for _, args := range [][]string{{"daemon-reload"}, {"enable", "--quiet", agentUnit}, {"restart", agentUnit}} {
		if _, err := s.run("systemctl", append([]string{"--user"}, args...)...); err != nil {
			return fmt.Errorf("systemd could not start the agent: %w", err)
		}
	}
	s.run("loginctl", "--no-ask-password", "enable-linger")
	s.waitForAnswer()
	return nil
}

func (s *setup) uninstall() error {
	if _, err := os.Stat(s.unitPath()); errors.Is(err, fs.ErrNotExist) {
		return nil
	}
	if _, err := s.run("systemctl", "--user", "disable", "--now", agentUnit); err != nil {
		return fmt.Errorf("systemd could not stop the agent: %w", err)
	}
	for _, path := range []string{s.unitPath(), s.programPath()} {
		if err := os.Remove(path); err != nil && !errors.Is(err, fs.ErrNotExist) {
			return err
		}
	}
	s.run("systemctl", "--user", "daemon-reload")
	return nil
}

func (s *setup) firewallMark() string {
	return filepath.Join(filepath.Dir(s.tokenFile), "firewall-allowed")
}

func (s *setup) access() string {
	state := accessNotNeeded
	counters, _ := filepath.Glob("/sys/class/powercap/intel-rapl:*/energy_uj")
	for _, counter := range counters {
		dir := filepath.Dir(counter)
		if !strings.HasPrefix(readString(filepath.Join(dir, "name")), "package") {
			continue
		}
		f, err := os.Open(counter)
		if err != nil {
			return accessNeeded
		}
		f.Close()
		state = accessGranted
	}
	if _, err := s.run("systemctl", "is-active", "--quiet", "firewalld"); err == nil {
		if !exists(s.firewallMark()) {
			return accessNeeded
		}
		state = accessGranted
	}
	return state
}

func (s *setup) grantAccess() error {
	me, err := user.Current()
	if err != nil {
		return err
	}
	group, err := user.LookupGroupId(me.Gid)
	if err != nil {
		return err
	}
	if !plainName.MatchString(group.Name) {
		return fmt.Errorf("the group name %q cannot be used in a udev rule", group.Name)
	}
	if _, err := exec.LookPath("pkexec"); err != nil {
		return errNotSupported
	}
	_, err = s.run("pkexec", "/bin/sh", "-c", accessScript, "fleety-access", group.Name, fmt.Sprint(s.port))
	var exit *exec.ExitError
	if errors.As(err, &exit) && exit.ExitCode() == 126 {
		return errCancelled
	} else if errors.As(err, &exit) && exit.ExitCode() == 127 {
		return errors.New("this needs an administrator password, and none was accepted")
	} else if err != nil {
		return fmt.Errorf("the access could not be set up: %w", err)
	}
	return writeFile(s.firewallMark(), nil, 0o600)
}

func hasTailscale() bool {
	_, err := exec.LookPath("tailscale")
	return err == nil
}
