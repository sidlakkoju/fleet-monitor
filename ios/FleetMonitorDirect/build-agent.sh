#!/bin/zsh
set -euo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin" GOTOOLCHAIN=auto CGO_ENABLED=1
command -v go >/dev/null || { echo "error: Install Go first: brew install go"; exit 1 }
agent="$SRCROOT/../agent"
version=${FLEET_AGENT_VERSION:-$(git -C "$agent" describe --always --dirty 2>/dev/null || echo dev)}
target="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH/fleet-agent"
unset CC CXX CFLAGS LDFLAGS
export SDKROOT MACOSX_DEPLOYMENT_TARGET
mkdir -p "$DERIVED_FILE_DIR"
cd "$agent"
slices=()
for arch in ${=ARCHS}; do
  slice="$DERIVED_FILE_DIR/fleet-agent-$arch"
  GOARCH=${arch/x86_64/amd64} CC="clang -arch $arch" \
    go build -trimpath -buildvcs=false -ldflags "-s -w -X main.version=$version" -o "$slice" .
  slices+=("$slice")
done
mkdir -p "${target:h}"
lipo -create -output "$target" "${slices[@]}"
if [[ ${CODE_SIGNING_ALLOWED:-} != NO ]]; then
  codesign --force --options runtime --identifier com.sidlakkoju.fleetmonitor.agent --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$target"
fi
