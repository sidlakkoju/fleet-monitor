#!/usr/bin/env bash
# Let the agent read the CPU's energy counter. Needs root once; safe to repeat.
# usage: sudo deploy/install-linux-power.sh <user the agent runs as>
set -euo pipefail
[[ $EUID == 0 && $# == 1 ]] || { echo "usage: sudo $0 <user the agent runs as>" >&2; exit 2; }
group=$(id -gn -- "$1")
root=$(cd "$(dirname "$0")/.." && pwd)
rule=/etc/udev/rules.d/70-fleet-agent-power.rules
sed "s/__GROUP__/$group/g" "$root/deploy/70-fleet-agent-power.rules" >"$rule"
chmod 644 "$rule"
udevadm control --reload
udevadm trigger --action=add --subsystem-match=powercap --settle
ls -l /sys/class/powercap/intel-rapl:*/energy_uj
