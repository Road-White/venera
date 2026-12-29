#!/usr/bin/env bash
# Artifact only. Do not create a release or sign an app with an unapproved identity.
set -euo pipefail
[[ $# == 2 ]] || { echo "Usage: $0 <Runner.app> <output-dir>" >&2; exit 2; }
app="$1"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
plist="$app/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")
platform=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleSupportedPlatforms:0' "$plist")
[[ "$platform" == iPhoneOS ]]
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/verify_apple_binary.sh"
verify_apple_arch "$app/$executable" arm64 | tee "$out/architecture.txt"
verify_unsigned_candidate "$app" "$out/signing.txt"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
ditto "$app" "$stage/Payload/Runner.app"
ipa="Venera-${version}-iOS-unsigned-candidate.ipa"
(cd "$stage" && /usr/bin/zip -qry "$out/$ipa" Payload)
unzip -tq "$out/$ipa"
(cd "$out" && shasum -a 256 "$ipa" > "$ipa.sha256" && shasum -a 256 -c "$ipa.sha256")
printf 'platform=%s\nversion=%s\nsigning=requires user signing; see signing.txt\n' "$platform" "$version" > "$out/package.txt"
