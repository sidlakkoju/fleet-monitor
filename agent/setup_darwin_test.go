package main

import (
	"errors"
	"log"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func scriptRig(t *testing.T) (s *setup, printsLeft *int) {
	s, calls := setupRig(t)
	quiet := s.run
	for _, path := range []string{s.scriptPlist(), s.scriptProgram()} {
		if err := writeFile(path, []byte("x"), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	left := 1 << 30
	s.run = func(name string, args ...string) (string, error) {
		quiet(name, args...)
		switch args[0] {
		case "print":
			if left == 0 {
				return "", errors.New("no such service")
			}
			left--
		case "bootout":
			left = 2
		case "-version":
			return "abc1234\n", nil
		}
		return "", nil
	}
	t.Cleanup(func() { t.Log(*calls) })
	return s, &left
}

func TestSetupSeesTheScriptAgent(t *testing.T) {
	s, _ := scriptRig(t)
	got := askSetup(t, s, "status").Monitoring
	if want := (SetupMonitoring{Supported: true, On: true, Version: "abc1234"}); got != want {
		t.Fatalf("%+v", got)
	}
}

func TestSetupRemovesTheScriptAgentOnceItStopped(t *testing.T) {
	for _, action := range []string{"monitoring-on", "monitoring-off"} {
		s, left := scriptRig(t)
		start := time.Now()
		got := askSetup(t, s, action)
		if got.Error != "" || got.Monitoring.On || *left != 0 {
			t.Fatalf("%s: %+v, %d left", action, got, *left)
		}
		if exists(s.scriptPlist()) || exists(s.scriptProgram()) {
			t.Errorf("%s left files", action)
		}
		if exists(s.tokenFile) != (action == "monitoring-on") {
			t.Errorf("%s: token file is wrong", action)
		}
		if took := time.Since(start); took > setupWait {
			t.Errorf("%s waited %v", action, took)
		}
	}
}

func TestSetupKeepsAScriptAgentThatDoesNotStop(t *testing.T) {
	s, _ := scriptRig(t)
	s.run = func(_ string, args ...string) (string, error) {
		if args[0] == "bootout" {
			return "", errors.New("exit status 5")
		}
		return "", nil
	}
	got := askSetup(t, s, "monitoring-on")
	if !got.Monitoring.On || !strings.Contains(got.Error, "launchd could not stop") || !exists(s.scriptPlist()) || !exists(s.scriptProgram()) {
		t.Fatalf("%+v", got)
	}
}

func TestLogToAFileInTheHomeFolder(t *testing.T) {
	home := t.TempDir()
	path := expandHome("~/Library/Logs/agent.log", home)
	if path != filepath.Join(home, "Library/Logs/agent.log") || expandHome("/tmp/x", home) != "/tmp/x" {
		t.Fatal(path)
	}
	flags := log.Flags()
	defer func() {
		log.SetOutput(os.Stderr)
		log.SetFlags(flags)
	}()
	if err := logTo(path); err != nil {
		t.Fatal(err)
	}
	log.Print("hello")
	if text, _ := os.ReadFile(path); !strings.HasSuffix(string(text), " hello\n") {
		t.Fatalf("%q", text)
	}
}
