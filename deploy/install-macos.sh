#!/usr/bin/env bash
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/.." && pwd)
label=com.sidlakkoju.fleet-agent
port=9977
conf="$HOME/.config/fleet-monitor"
bin="$HOME/.local/bin/fleet-agent"
plist="$HOME/Library/LaunchAgents/$label.plist"
log="$HOME/Library/Logs/fleet-agent.log"
domain="gui/$UID"

go=$(command -v go || true)
[[ -n $go ]] || go=/opt/homebrew/bin/go
[[ -x $go ]] || { echo "Install Go first: brew install go" >&2; exit 1; }
xcrun --find clang >/dev/null 2>&1 || { echo "Install the Command Line Tools first: xcode-select --install" >&2; exit 1; }

# Some distributions stop Go from fetching the version that go.mod asks for.
export GOTOOLCHAIN=auto

version=$(git -C "$root" describe --always --dirty)
mkdir -p "$conf" "$HOME/.local/bin" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
chmod 700 "$conf"
(cd "$root/agent" && CGO_ENABLED=1 "$go" build -trimpath -ldflags "-s -w -X main.version=$version" -o "$bin.new" .)
chmod 755 "$bin.new"
mv -f "$bin.new" "$bin"

if [[ ! -s "$conf/token" ]]; then
  od -An -N32 -tx1 /dev/urandom | tr -d ' \n' >"$conf/token"
fi
chmod 600 "$conf/token"

sed "s|__HOME__|$HOME|g" "$root/deploy/$label.plist" >"$plist.new"
plutil -lint -s "$plist.new"
chmod 644 "$plist.new"
mv -f "$plist.new" "$plist"

launchctl bootout "$domain/$label" 2>/dev/null || true
started=
for _ in {1..20}; do
  if launchctl bootstrap "$domain" "$plist" 2>/dev/null; then
    started=1
    break
  fi
  sleep 0.5
done
[[ -n $started ]] || { echo "launchctl could not start $label" >&2; exit 1; }

for _ in {1..40}; do
  pid=$(launchctl print "$domain/$label" 2>/dev/null | awk '$1 == "pid" {print $3; exit}')
  if [[ -n $pid ]]; then
    addr=$(lsof -nP -a -p "$pid" -iTCP:"$port" -sTCP:LISTEN -Fn 2>/dev/null | sed -n 's/^n//p' || true)
    if [[ $addr == 100.*:"$port" ]] &&
      code=$(curl -s -m 3 -o /dev/null -w '%{http_code}' "http://$addr/v1/status") && [[ $code == 401 ]]; then
      echo "fleet-agent $version is listening on $addr"
      echo "Token file: $conf/token"
      echo "To add it to the app, run: $bin -pair"
      [[ -e "$conf/ai-usage" ]] || echo "To show the limits of your AI plans too, run: $bin -ai-usage on"
      exit 0
    fi
  fi
  sleep 0.5
done
echo "The agent is not listening yet. Is Tailscale connected? See $log" >&2
exit 1
