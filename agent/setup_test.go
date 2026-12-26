package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func setupRig(t *testing.T) (*setup, *[]string) {
	home := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", "")
	t.Setenv("CODEX_HOME", "")
	t.Setenv("CLAUDE_CONFIG_DIR", "")
	calls := &[]string{}
	s := newSetup(home, filepath.Join(home, ".config/fleet-monitor/token"), 9)
	s.run = func(name string, args ...string) (string, error) {
		*calls = append(*calls, strings.Join(append([]string{filepath.Base(name)}, args...), " "))
		if strings.Contains(strings.Join(args, " "), "firewalld") {
			return "", errors.New("inactive")
		}
		return "", nil
	}
	return s, calls
}

func askSetup(t *testing.T, s *setup, action string) SetupStatus {
	t.Helper()
	var out bytes.Buffer
	if err := s.do(action, &out); err != nil {
		t.Fatal(err)
	}
	var status SetupStatus
	if err := json.Unmarshal(out.Bytes(), &status); err != nil {
		t.Fatal(err)
	}
	return status
}

func TestSetupStatusChangesNothing(t *testing.T) {
	s, _ := setupRig(t)
	if got := askSetup(t, s, "status"); got.Monitoring.On || got.AI.On || got.Error != "" || got.V != 1 {
		t.Fatalf("%+v", got)
	}
	if left, _ := os.ReadDir(s.home); len(left) != 0 {
		t.Errorf("status created %v", left)
	}
}

func TestSetupSwitchesAIUsage(t *testing.T) {
	s, _ := setupRig(t)
	if got := askSetup(t, s, "ai-on"); !got.AI.On {
		t.Fatalf("%+v", got)
	}
	if got := askSetup(t, s, "ai-off"); got.AI.On {
		t.Fatalf("%+v", got)
	}
	if got := askSetup(t, s, "ai-off"); got.AI.On || got.Error != "" {
		t.Fatalf("off twice: %+v", got)
	}
}

func TestSetupRefusesUnknownActions(t *testing.T) {
	s, _ := setupRig(t)
	if err := s.do("remove-everything", &bytes.Buffer{}); err == nil {
		t.Fatal("accepted")
	}
}

func TestEnsureTokenKeepsAnExistingOne(t *testing.T) {
	path := filepath.Join(t.TempDir(), "conf", "token")
	if err := ensureToken(path); err != nil {
		t.Fatal(err)
	}
	first, err := loadToken(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := ensureToken(path); err != nil {
		t.Fatal(err)
	}
	if again, _ := loadToken(path); again != first || len(first) != 64 {
		t.Fatalf("%q then %q", first, again)
	}
}

func TestQRRowsAreSquare(t *testing.T) {
	rows, err := qrRows("fleety://pair?host=100.101.102.103&port=9977&code=abcdefgh23456789&name=desktop")
	if err != nil {
		t.Fatal(err)
	}
	for _, row := range rows {
		if len(row) != len(rows) || strings.Trim(row, "01") != "" {
			t.Fatalf("%d rows, one is %q", len(rows), row)
		}
	}
	if !strings.HasPrefix(rows[0], "1111111") {
		t.Errorf("no finder pattern: %q", rows[0])
	}
}
