#!/usr/bin/env bash
set -euo pipefail
[[ $# == 1 && $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: $0 <version, such as 0.2.0>" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
cache="$root/build/release-cache" out="$root/build/release"
mkdir -p "$cache" "$out"
docker build -q -t fleety-bundle "$root/deploy/linux-bundle" >/dev/null
docker run --rm --tmpfs /work:exec,size=3g -v "$root:/src:ro" -v "$cache:/cache" -v "$out:/out" fleety-bundle bash /src/deploy/linux-bundle/build.sh "$1"
