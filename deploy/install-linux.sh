#!/usr/bin/env bash
# Build and install the agent as a systemd user service. Safe to run again to upgrade.
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/.." && pwd)
port=9977
conf="$HOME/.config/fleet-monitor"
bin="$HOME/.local/bin/fleet-agent"

command -v go >/dev/null || { echo "Install Go first." >&2; exit 1; }
ip=$(tailscale ip -4) || { echo "Tailscale is not running." >&2; exit 1; }

# Some distributions stop Go from fetching the version that go.mod asks for.
export GOTOOLCHAIN=auto

version=$(git -C "$root" describe --always --dirty)
mkdir -p "$conf" "$HOME/.local/bin" "$HOME/.config/systemd/user"
chmod 700 "$conf"
(cd "$root/agent" && CGO_ENABLED=0 go build -trimpath -ldflags "-s -w -X main.version=$version" -o "$bin.new" .)
chmod 755 "$bin.new"
mv "$bin.new" "$bin"

if [[ ! -s "$conf/token" ]]; then
  od -An -N32 -tx1 /dev/urandom | tr -d ' \n' >"$conf/token"
fi
chmod 600 "$conf/token"

install -m 644 "$root/deploy/fleet-agent.service" "$HOME/.config/systemd/user/fleet-agent.service"
systemctl --user daemon-reload
systemctl --user enable --quiet fleet-agent.service
systemctl --user restart fleet-agent.service
if [[ $(loginctl show-user "$USER" -p Linger --value) != yes ]]; then
  echo "To start at boot without logging in, run: loginctl enable-linger"
fi

if compgen -G '/sys/class/powercap/intel-rapl:*/energy_uj' >/dev/null && ! cat /sys/class/powercap/intel-rapl:0/energy_uj >/dev/null 2>&1; then
  echo "To log energy use as well, run once: sudo $root/deploy/install-linux-power.sh $USER"
fi

for _ in 1 2 3 4 5 6 7 8 9 10; do
  if code=$(curl -s -m 3 -o /dev/null -w '%{http_code}' "http://$ip:$port/v1/status") && [[ $code == 401 ]]; then
    echo "fleet-agent $version is listening on $ip:$port"
    echo "Token file: $conf/token"
    echo "To add it to the app, run: $bin -pair"
    [[ -e "$conf/ai-usage" ]] || echo "To show the limits of your AI plans too, run: $bin -ai-usage on"
    if systemctl is-active --quiet ufw; then
      echo "ufw is on. Allow the tailnet in once with:"
      echo "  sudo ufw allow in on tailscale0 to any port $port proto tcp comment 'Fleet Monitor'"
    fi
    exit 0
  fi
  sleep 0.5
done
echo "The agent did not answer. See: journalctl --user -u fleet-agent" >&2
exit 1
