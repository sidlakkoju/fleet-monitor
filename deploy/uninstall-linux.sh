#!/usr/bin/env bash
# Remove the agent. Keeps the token unless called with --purge.
set -euo pipefail
systemctl --user disable --now fleet-agent.service 2>/dev/null || true
rm -f "$HOME/.config/systemd/user/fleet-agent.service" "$HOME/.local/bin/fleet-agent"
systemctl --user daemon-reload
if [[ ${1:-} == --purge ]]; then
  rm -f "$HOME/.config/fleet-monitor/"{token,pairing.json,pairing.lock}
fi
echo "fleet-agent removed"
