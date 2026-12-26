#!/usr/bin/env bash
set -euo pipefail
version=$1
src=/src out=/out work=/work here=/src/deploy/linux-bundle
qt=/usr/lib/x86_64-linux-gnu/qt6
root=$work/fleety

rm -rf "${work:?}"/*
mkdir -p "$root/bin" "$root/lib/fleety" "$root/plugins" "$root/qml" "$root/share"

(cd "$src/agent" && CGO_ENABLED=0 go build -buildvcs=false -trimpath -ldflags "-s -w -X main.version=$version" -o "$root/lib/fleety/fleety-local" .) &
agent=$!
cmake -S "$src/linux" -B /cache/build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$root" -DFLEETY_DEBUG=OFF -DFLEETY_VERSION="$version" >/cache/configure.log ||
  { cat /cache/configure.log; exit 1; }
nice cmake --build /cache/build
cmake --install /cache/build --strip >/dev/null
wait "$agent"

for plugin in platforms/libqwayland-generic.so platforms/libqwayland-egl.so platforms/libqwayland.so platforms/libqxcb.so platforms/libqoffscreen.so \
  wayland-shell-integration wayland-graphics-integration-client wayland-decoration-client xcbglintegrations iconengines imageformats/libqsvg.so \
  tls networkinformation platforminputcontexts styles kf6/kirigami kf6/kwindowsystem; do
  [[ -e $qt/plugins/$plugin ]] || continue
  mkdir -p "$root/plugins/$(dirname "$plugin")"
  cp -rL "$qt/plugins/$plugin" "$root/plugins/$(dirname "$plugin")/"
done
for module in QML QtQml QtQuick QtCore org/kde/desktop org/kde/kirigami org/kde/qqc2desktopstyle org/kde/sonnet; do
  [[ -e $qt/qml/$module ]] || continue
  mkdir -p "$root/qml/$(dirname "$module")"
  cp -rL "$qt/qml/$module" "$root/qml/$(dirname "$module")/"
done
rm -rf "$root"/qml/QtQuick/{Controls/{Imagine,Material,Universal,FluentWinUI3,designer},VirtualKeyboard,Scene2D,Scene3D,Pdf,Timeline}
printf '[Paths]\nPrefix = ..\nPlugins = plugins\nQmlImports = qml\n' >"$root/bin/qt.conf"

missing=$(grep -rhoE '^import +[A-Za-z][A-Za-z0-9.]+' --include=*.qml "$root/qml" "$src/linux/qml" | awk '{print $2}' | sort -u |
  grep -vE '^(Fleety.*|Qt\.labs\.folderlistmodel|QtQuick\.Controls\.(Imagine|Material|Universal|FluentWinUI3).*)$' |
  while read -r module; do [[ -d $root/qml/${module//.//} ]] || echo "$module"; done)
[[ -z $missing ]] || { echo "Missing QML modules: $missing" >&2; exit 1; }

mkdir -p "$root/share/icons" "$root/share/color-schemes"
names=$(cd "$src/linux" && grep -rohE '"[a-z][a-z0-9]*(-[a-z0-9]+)+"|"window"' qml src | tr -d '"' | sort -u)
(
  cd /usr/share/icons/breeze-dark
  install -Dm644 index.theme "$root/share/icons/breeze-dark/index.theme"
  for name in $names window-close window-close-symbolic dialog-ok dialog-cancel dialog-close edit-clear edit-copy edit-cut edit-undo edit-redo edit-select-all go-down go-up go-next go-previous arrow-down arrow-up arrow-left arrow-right; do
    find . -name "$name.svg" -exec sh -c 'for f; do install -Dm644 "$f" "$0/$f"; done' "$root/share/icons/breeze-dark" {} +
  done
)
cp /usr/share/color-schemes/BreezeDark.colors "$root/share/color-schemes/"

cp -L /usr/lib/x86_64-linux-gnu/libsecret-1.so.0 "$root/lib/"
mapfile -t system <"$here/system-libraries"
declare -A skip
for name in "${system[@]}"; do skip[$name]=1; done
binaries() { find "$root/bin" "$root/lib" "$root/plugins" "$root/qml" -type f \( -name '*.so*' -o -name fleety \); }
while :; do
  added=
  while read -r name path; do
    [[ -n ${skip[$name]:-} || -e $root/lib/$name ]] && continue
    cp -L "$path" "$root/lib/$name"
    added=1
  done < <(binaries | xargs -r ldd 2>/dev/null | awk '$2 == "=>" && $3 ~ /^\// {print $1, $3}' | sort -u)
  [[ -n $added ]] || break
done
if binaries | xargs ldd 2>/dev/null | grep 'not found'; then exit 1; fi

while read -r binary; do
  [[ $binary == */fleety-local ]] && continue
  up=$(realpath --relative-to="$(dirname "$binary")" "$root/lib")
  patchelf --force-rpath --set-rpath "\$ORIGIN/$up" "$binary"
  strip --strip-unneeded "$binary" 2>/dev/null || true
done < <(binaries)

mkdir -p "$root/share/doc"
for package in $(for f in "$root"/lib/*.so*; do dpkg -S "*/$(basename "$f")" 2>/dev/null | cut -d: -f1 | head -1; done | sort -u); do
  [[ -f /usr/share/doc/$package/copyright ]] && install -Dm644 "/usr/share/doc/$package/copyright" "$root/share/doc/$package/copyright"
done
cp "$src/LICENSE" "$root/share/doc/LICENSE"

app=$work/AppDir
mkdir -p "$app"
cp -a "$root" "$app/usr"
ln -s usr/bin/fleety "$app/AppRun"
cp "$root/share/applications/com.sidlakkoju.fleety.desktop" "$root/share/icons/hicolor/scalable/apps/com.sidlakkoju.fleety.svg" "$app/"
ln -s com.sidlakkoju.fleety.svg "$app/.DirIcon"
runtime=/cache/runtime-x86_64-20251108
[[ -f $runtime ]] || curl -fsSL -o "$runtime" https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
echo "2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d  $runtime" | sha256sum -c --quiet
mksquashfs "$app" "$work/app.squashfs" -root-owned -noappend -comp zstd -Xcompression-level 19 -quiet -no-progress
cat "$runtime" "$work/app.squashfs" >"$out/Fleety-x86_64.AppImage"
chmod 755 "$out/Fleety-x86_64.AppImage"

sed "s/__VERSION__/$version/" "$here/nfpm.yaml" >"$work/nfpm.yaml"
cd "$work"
for kind in deb:Fleety-x86_64.deb rpm:Fleety-x86_64.rpm archlinux:Fleety-x86_64.pkg.tar.zst; do
  go run github.com/goreleaser/nfpm/v2/cmd/nfpm@v2.49.2 package -f nfpm.yaml -p "${kind%%:*}" -t "$out/${kind#*:}" >/dev/null
done
chown -R "$(stat -c %u:%g /out)" /out
ls -l /out
