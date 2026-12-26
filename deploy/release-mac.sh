#!/bin/zsh
# Build the Mac app for direct download from a commit: Fleety with the agent
# inside, signed with Developer ID, in build/Fleety-macOS.dmg.
#
# usage: release-mac.sh <commit> <version, such as 0.2.1> [--skip-notarize]
#
# Needs xcodegen, Go and a "Developer ID Application" certificate with its key in
# the keychain. It builds in the temporary folder, which macOS clears by itself.
# Optional, in the environment:
#   DEVELOPMENT_TEAM  Apple team ID, if there are certificates of several teams
#   NOTARY_PROFILE    notarytool keychain profile (default: fleety-notary)
set -euo pipefail
umask 022
usage() { echo "usage: ${ZSH_ARGZERO:t} <commit> <version, such as 0.2.1> [--skip-notarize]" >&2; exit 2 }
[[ $# -ge 2 && $1 != -* && $2 =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || usage
version=$2
notarize=1
for option in "${@:3}"; do
  case $option in
    --skip-notarize) notarize= ;;
    *) usage ;;
  esac
done
root=${0:A:h:h}
cd "$root"
commit=$(git rev-parse --verify --end-of-options "$1^{commit}")
profile=${NOTARY_PROFILE:-fleety-notary}
if [[ -n $notarize ]]; then
  git fetch -q origin main
  git merge-base --is-ancestor "$commit" origin/main || { echo "Push the commit to main first, or use --skip-notarize." >&2; exit 1 }
  xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1 ||
    { echo "No working notary credentials named $profile. See ios/README.md." >&2; exit 1 }
fi

certificates=(${(f)"$(security find-identity -v -p codesigning | grep '"Developer ID Application: ' || true)"})
[[ -z ${DEVELOPMENT_TEAM:-} ]] || certificates=(${(M)certificates:#*"($DEVELOPMENT_TEAM)\""})
(( ${#certificates} > 0 )) || { echo "No Developer ID Application certificate with its key was found." >&2; exit 1 }
teams=(${(u)${certificates%\)\"}##*\(})
(( ${#teams} == 1 )) || { echo "Set DEVELOPMENT_TEAM. There are certificates of several teams." >&2; exit 1 }
team=$teams[1]
identity=${${=certificates[1]}[2]}

work=$(mktemp -d)
git archive "$commit" ios agent | tar -xf - -C "$work"
cd "$work/ios"
xcodegen generate -q
xcodebuild -project FleetMonitor.xcodeproj -scheme FleetMonitorDirect -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$work/dd" -archivePath "$work/Fleety.xcarchive" \
  CODE_SIGNING_ALLOWED=NO MARKETING_VERSION="$version" FLEET_AGENT_VERSION="$version" -quiet archive
stage="$work/dmg"
app="$stage/Fleety.app"
mkdir "$stage"
ditto "$work/Fleety.xcarchive/Products/Applications/Fleety.app" "$app"
ln -s /Applications "$stage/Applications"

sign() { codesign --force --sign "$identity" --timestamp "$@" 2>&1 | sed "s/$team/<team>/g; s/$identity/<identity>/g" }
nested=(${(f)"$(find "$app/Contents" \( -name '*.dylib' -o -name '*.framework' -o -name '*.xpc' -o -name '*.appex' \) -prune -print)"})
for item in $nested; do sign --options runtime "$item"; done
sign --options runtime --identifier com.sidlakkoju.fleetmonitor.agent "$app/Contents/MacOS/fleet-agent"
sign --options runtime "$app"

check() {
  codesign --verify --deep --strict "$1"
  [[ $(codesign -dvv "$1" 2>&1) == *"TeamIdentifier=$team"* ]] || { echo "Wrong team in ${1:t}" >&2; exit 1 }
}
for program in "$app" "$app/Contents/MacOS/fleet-agent"; do
  check "$program"
  [[ $(codesign -dv "$program" 2>&1) == *flags=*runtime* ]] || { echo "No hardened runtime in ${program:t}" >&2; exit 1 }
done
[[ $(codesign -d --entitlements - --xml "$app" 2>/dev/null) != *get-task-allow* ]] || { echo "This is a debug build." >&2; exit 1 }
plutil -lint -s "$app/Contents/Library/LaunchAgents/com.sidlakkoju.fleetmonitor.agent.plist"

dmg="$work/Fleety-macOS.dmg"
hdiutil create -quiet -volname Fleety -srcfolder "$stage" -fs HFS+ -format UDZO "$dmg"
sign --identifier com.sidlakkoju.fleetmonitor.dmg "$dmg"
check "$dmg"
if [[ -n $notarize ]]; then
  result=$(xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait --output-format json) || true
  if [[ $(plutil -extract status raw - <<<"$result" 2>/dev/null) != Accepted ]]; then
    id=$(plutil -extract id raw - <<<"$result" 2>/dev/null) || id=
    echo "Apple did not accept the DMG.${id:+ See: xcrun notarytool log $id --keychain-profile $profile}" >&2
    exit 1
  fi
  xcrun stapler staple -q "$dmg"
  xcrun stapler validate -q "$dmg"
  spctl --assess --type open --context context:primary-signature "$dmg"
  spctl --assess --type execute "$app"
fi
mkdir -p "$root/build"
mv -f "$dmg" "$root/build/Fleety-macOS.dmg"
echo "Built Fleety $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") (${commit[1,7]}, $(lipo -archs "$app/Contents/MacOS/fleet-agent")) in build/Fleety-macOS.dmg"
[[ -n $notarize ]] || echo "Not notarized: macOS will refuse it on other Macs."
