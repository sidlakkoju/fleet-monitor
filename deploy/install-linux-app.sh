#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
build="$root/build/linux-app"
prefix="$HOME/.local"
id=com.sidlakkoju.fleety

for tool in go cmake c++; do
  command -v "$tool" >/dev/null || { echo "Install $tool first. linux/README.md lists the packages." >&2; exit 1; }
done
export GOTOOLCHAIN=auto

version=$(git -C "$root" describe --always --dirty)
jobs=$(( ($(nproc) + 1) / 2 ))
generator=()
[[ -f "$build/CMakeCache.txt" ]] || ! command -v ninja >/dev/null || generator=(-G Ninja)

mkdir -p "$build"
if ! cmake -S "$root/linux" -B "$build" "${generator[@]}" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" \
  -DFLEETY_DEBUG=OFF -DFLEETY_VERSION="$version" >"$build/configure.log" 2>&1; then
  cat "$build/configure.log" >&2
  echo "A package is missing. linux/README.md lists what the app needs." >&2
  exit 1
fi
nice cmake --build "$build" --parallel "$jobs"
(cd "$root/agent" && CGO_ENABLED=0 nice go build -trimpath -ldflags "-s -w -X main.version=$version" -o "$build/fleety-local" .)

mkdir -p "$prefix/bin" "$prefix/lib/fleety"
install -m 755 "$build/fleety-local" "$prefix/lib/fleety/fleety-local.new"
mv "$prefix/lib/fleety/fleety-local.new" "$prefix/lib/fleety/fleety-local"
cmake --install "$build" --strip >/dev/null
desktop="$prefix/share/applications/$id.desktop"
sed -i "s|^Exec=.*|Exec=\"$prefix/bin/fleety\" %u|" "$desktop"

command -v update-desktop-database >/dev/null && update-desktop-database -q "$prefix/share/applications"
if command -v xdg-mime >/dev/null; then
  xdg-mime default "$id.desktop" x-scheme-handler/fleety x-scheme-handler/fleetmonitor
fi
touch "$prefix/share/icons/hicolor"
command -v kbuildsycoca6 >/dev/null && kbuildsycoca6 >/dev/null 2>&1 || true

echo "Fleety $version is installed. Open it from the menu, or run: $prefix/bin/fleety"
echo "To add another machine, run 'fleet-agent -pair-code' there, then here: $prefix/bin/fleety 'fleety://pair?…'"
if pgrep -u "$USER" -x fleety >/dev/null; then
  echo "Fleety is running. Quit it from its tray icon and open it again to use the new version."
fi
