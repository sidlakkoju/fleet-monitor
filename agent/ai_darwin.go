package main

import (
	"context"
	"errors"
	"os/exec"
	"time"
)

// readClaudeKeychain reads the item with Apple's own tool, which is also what
// Claude Code creates it with, so macOS does not have to ask for permission.
func readClaudeKeychain() ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	out, err := exec.CommandContext(ctx, "/usr/bin/security", "find-generic-password", "-s", "Claude Code-credentials", "-w").Output()
	var exit *exec.ExitError
	if errors.As(err, &exit) && exit.ExitCode() == 44 { // errSecItemNotFound
		return nil, errNoLogin
	}
	return out, err
}
