#!/usr/bin/env bash
set -euo pipefail
label=com.sidlakkoju.fleet-agent
launchctl bootout "gui/$UID/$label" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$label.plist" "$HOME/.local/bin/fleet-agent" "$HOME/Library/Logs/fleet-agent.log"
if [[ ${1:-} == --purge ]]; then
  rm -f "$HOME/.config/fleet-monitor/"{token,pairing.json,pairing.lock,ai-usage}
  rm -rf "$HOME/.local/share/fleet-monitor" "$HOME/.config/fleet-monitor/inbox"
  rmdir "$HOME/.config/fleet-monitor" 2>/dev/null || true
  echo "fleet-agent and its token and log removed"
else
  echo "fleet-agent removed, token and log kept"
fi
