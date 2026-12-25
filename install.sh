#!/usr/bin/env bash
# Build and install the agent on this machine. Safe to run again to upgrade.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
case $(uname -s) in
  Linux) exec bash "$root/deploy/install-linux.sh" ;;
  Darwin) exec bash "$root/deploy/install-macos.sh" ;;
  *) echo "The agent runs on Linux and macOS only." >&2; exit 1 ;;
esac
