#!/bin/zsh
# Build the iPhone app, or with --mac the Mac app, from a commit on origin/main.
# Only --upload sends it to App Store Connect, where the build can go to internal
# and external testers. Both apps belong to the same App Store Connect record.
#
# Needs xcodegen, and in the environment:
#   DEVELOPMENT_TEAM  Apple team ID
#   ASC_KEY_DIR       folder with one App Store Connect team key, AuthKey_<ID>.p8,
#                     and its issuer ID in a file named issuer-id
#                     (default: ~/.config/fleet-monitor/app-store-connect)
set -euo pipefail
umask 022
usage() { echo "usage: $0 <commit> [--mac] [--upload]" >&2; exit 2 }
[[ $# -ge 1 && $1 != -* ]] || usage
scheme=FleetMonitor platform=iOS upload=
for option in "${@:2}"; do
  case $option in
    --mac) scheme=FleetMonitorMac platform=macOS ;;
    --upload) upload=1 ;;
    *) usage ;;
  esac
done
team_id=${DEVELOPMENT_TEAM:-}
[[ -n $team_id ]] || { echo "Set DEVELOPMENT_TEAM to your Apple team ID." >&2; exit 2; }
root=${0:A:h:h}
cd "$root"
git fetch -q origin main
commit=$(git rev-parse --verify --end-of-options "$1^{commit}")
git merge-base --is-ancestor "$commit" origin/main || { echo "Push the commit to main first." >&2; exit 1; }

key_dir="${ASC_KEY_DIR:-$HOME/.config/fleet-monitor/app-store-connect}"
keys=("$key_dir"/AuthKey_*.p8(N))
if (( ${#keys} != 1 )) || [[ ! -r "$key_dir/issuer-id" ]]; then
  echo "Expected one AuthKey_<ID>.p8 and issuer-id in $key_dir" >&2
  exit 1
fi
key_id=${${keys[1]:t:r}#AuthKey_}
issuer=$(<"$key_dir/issuer-id")
if [[ -z "$key_id" || -z "$issuer" ]]; then
  echo "Missing key ID or issuer ID in $key_dir" >&2
  exit 1
fi
auth=(-allowProvisioningUpdates -authenticationKeyPath "${keys[1]}" -authenticationKeyID "$key_id"
  -authenticationKeyIssuerID "$issuer")

archive_dir="$HOME/Library/Developer/Xcode/Archives/$(git show -s --format=%cs "$commit")"
archive="$archive_dir/$scheme $commit.xcarchive"
work=$(mktemp -d "$HOME/Library/Caches/fleet-monitor-testflight.XXXXXX")
trap 'rm -rf "$work"' EXIT

if [[ ! -d "$archive" ]]; then
  mkdir -p "$archive_dir"
  git archive "$commit" ios | tar -xf - -C "$work"
  cd "$work/ios"
  xcodegen generate -q
  signing=("${auth[@]}")
  [[ $platform == macOS ]] && signing=(CODE_SIGNING_ALLOWED=NO)
  xcodebuild -project FleetMonitor.xcodeproj -scheme $scheme -configuration Release \
    -destination 'generic/platform='$platform -derivedDataPath "$work/dd" "${signing[@]}" \
    -archivePath "$work/FleetMonitor.xcarchive" DEVELOPMENT_TEAM="$team_id" -quiet archive
  if [[ $platform == macOS ]]; then
    sed "s/\$(AppIdentifierPrefix)/$team_id./; s/\$(CFBundleIdentifier)/com.sidlakkoju.fleetmonitor/" \
      FleetMonitorMac/Fleety.entitlements > "$work/Fleety.entitlements"
    codesign --sign - --options runtime --entitlements "$work/Fleety.entitlements" \
      "$work/FleetMonitor.xcarchive/Products/Applications/Fleety.app"
  fi
  mv "$work/FleetMonitor.xcarchive" "$archive"
fi

info="$archive/Info.plist"
bundle=$(plutil -extract ApplicationProperties.CFBundleIdentifier raw "$info")
app="$archive/Products/$(plutil -extract ApplicationProperties.ApplicationPath raw "$info")"
if [[ $platform == macOS ]]; then
  group=$(codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -extract keychain-access-groups.0 raw -)
  team=${group%.$bundle}
else
  team=$(plutil -extract ApplicationProperties.Team raw "$info")
fi
if [[ $team != $team_id || $bundle != com.sidlakkoju.fleetmonitor ]]; then
  echo "Unexpected team or bundle in $archive" >&2
  exit 1
fi
codesign --verify --deep --strict "$app"
echo "Verified $bundle at $archive"
[[ -n $upload ]] || exit 0
if [[ $(plutil -p "$info") == *uploadedBuildNumber* ]]; then
  echo "This archive was already uploaded: $archive" >&2
  exit 1
fi

plist="$work/Upload.plist"
plutil -create xml1 "$plist"
plutil -insert method -string app-store-connect "$plist"
plutil -insert destination -string upload "$plist"
plutil -insert signingStyle -string automatic "$plist"
plutil -insert teamID -string "$team_id" "$plist"
plutil -insert manageAppVersionAndBuildNumber -bool true "$plist"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$plist" -exportPath "$work/export" "${auth[@]}" 2>&1 |
  sed "s/$issuer/<issuer>/g; s/$key_id/<key id>/g"
python3 - "$info" "$platform" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    a = plistlib.load(f)
builds = [e.get("uploadedBuildNumber", "?") for e in a.get("Distributions", [])
          if e.get("uploadEvent", {}).get("state") == "success"]
if not builds:
    sys.exit("Xcode recorded no upload. Check App Store Connect before retrying.")
p = a["ApplicationProperties"]
print(f"Uploaded {sys.argv[2]} {p['CFBundleIdentifier']} {p['CFBundleShortVersionString']} ({builds[-1]})")
PY
