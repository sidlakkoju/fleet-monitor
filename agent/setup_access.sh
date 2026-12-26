set -eu
group=$1 port=$2
if ls /sys/class/powercap/intel-rapl:*/energy_uj >/dev/null 2>&1; then
  rule=/etc/udev/rules.d/70-fleet-agent-power.rules
  chgrp=$(command -v chgrp) chmod=$(command -v chmod)
  printf '%s\n' "ACTION==\"add\", SUBSYSTEM==\"powercap\", KERNEL==\"intel-rapl:[0-9]*\", ATTR{name}==\"package-*\", RUN+=\"$chgrp $group /sys%p/energy_uj\", RUN+=\"$chmod 0440 /sys%p/energy_uj\"" >"$rule"
  chmod 644 "$rule"
  udevadm control --reload
  udevadm trigger --action=add --subsystem-match=powercap --settle
fi
if command -v ufw >/dev/null && ufw status | grep -q '^Status: active'; then
  ufw allow in on tailscale0 to any port "$port" proto tcp comment 'Fleety' >/dev/null
fi
if command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
  rich="rule family=\"ipv4\" source address=\"100.64.0.0/10\" port port=\"$port\" protocol=\"tcp\" accept"
  firewall-cmd --quiet --permanent --add-rich-rule="$rich"
  firewall-cmd --quiet --add-rich-rule="$rich"
fi
