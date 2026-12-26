#!/usr/bin/env bash
set -euo pipefail
prefix="$HOME/.local"
id=com.sidlakkoju.fleety
pkill -u "$USER" -x fleety || true
rm -f "$prefix/bin/fleety" "$prefix/lib/fleety/fleety-local" "$prefix/share/applications/$id.desktop" \
  "$prefix/share/icons/hicolor/scalable/apps/$id.svg" "$prefix/share/icons/hicolor/symbolic/apps/$id-symbolic.svg"
rmdir "$prefix/lib/fleety" 2>/dev/null || true
command -v update-desktop-database >/dev/null && update-desktop-database -q "$prefix/share/applications"
if [[ ${1:-} == --purge ]]; then
  rm -f "$HOME/.config/fleety/"{fleety.conf,machines.json,uses-wallet} "$prefix/share/fleety/tokens.v1"
  rmdir "$HOME/.config/fleety" "$prefix/share/fleety" 2>/dev/null || true
  echo "The saved machines may still be in your wallet, under $id. Remove that entry with KWalletManager."
fi
echo "Fleety removed. fleet-agent was not touched."
