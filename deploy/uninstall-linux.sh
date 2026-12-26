#!/usr/bin/env bash
# Remove the agent. Keeps the token and the power log unless called with --purge.
set -euo pipefail
systemctl --user disable --now fleet-agent.service 2>/dev/null || true
rm -f "$HOME/.config/systemd/user/fleet-agent.service" "$HOME/.local/bin/fleet-agent"
systemctl --user daemon-reload
if [[ ${1:-} == --purge ]]; then
  rm -f "$HOME/.config/fleet-monitor/"{token,pairing.json,pairing.lock,ai-usage}
  rm -rf "$HOME/.local/share/fleet-monitor" "$HOME/.config/fleet-monitor/inbox"
fi
echo "fleet-agent removed"
if [[ -e /etc/udev/rules.d/70-fleet-agent-power.rules ]]; then
  echo "To drop its access to the CPU energy counter: sudo rm /etc/udev/rules.d/70-fleet-agent-power.rules"
fi
