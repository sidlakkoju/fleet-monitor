package main

import (
	"errors"
	"os"
	"slices"
	"strings"
	"testing"
)

func TestSetupUnitMatchesTheInstallScript(t *testing.T) {
	script, err := os.ReadFile("../deploy/fleet-agent.service")
	if err != nil {
		t.Fatal(err)
	}
	if string(script) != unitText {
		t.Error("agent/setup_unit.service and deploy/fleet-agent.service differ")
	}
}

func TestSetupInstallsAndRemovesTheAgent(t *testing.T) {
	s, calls := setupRig(t)
	got := askSetup(t, s, "monitoring-on")
	if !got.Monitoring.On || !got.Monitoring.ByApp || got.Error != "" {
		t.Fatalf("%+v", got)
	}
	if !slices.Contains(*calls, "systemctl --user restart fleet-agent.service") {
		t.Errorf("not started: %v", *calls)
	}
	token, err := loadToken(s.tokenFile)
	if err != nil {
		t.Fatal(err)
	}
	if st, err := os.Stat(s.programPath()); err != nil || st.Mode().Perm() != 0o755 {
		t.Fatalf("%v %v", st, err)
	}
	if got := askSetup(t, s, "monitoring-off"); got.Monitoring.On || got.Error != "" {
		t.Fatalf("%+v", got)
	}
	if exists(s.programPath()) || exists(s.unitPath()) {
		t.Error("the agent is still there")
	}
	if kept, _ := loadToken(s.tokenFile); kept != token {
		t.Error("the token was not kept")
	}
}

func TestSetupReportsAFailedStart(t *testing.T) {
	s, _ := setupRig(t)
	s.run = func(name string, args ...string) (string, error) { return "", errors.New("no systemd") }
	if got := askSetup(t, s, "monitoring-on"); got.Monitoring.On || got.Monitoring.Supported || !strings.Contains(got.Error, "systemd could not start") {
		t.Fatalf("%+v", got)
	}
}
