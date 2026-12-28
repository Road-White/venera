#!/usr/bin/env bash
# Xcode simulator cold-start smoke; never treats a compiled app as a successful launch.
set -euo pipefail
if [[ $# != 2 ]]; then
  echo "Usage: $0 <Runner.app> <output-dir>" >&2
  exit 2
fi
app="$1"
out="$2"
mkdir -p "$out"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
xcrun simctl list devices available -j > "$out/devices.json"
selection="$(python3 "$script_dir/select_ios_simulator.py" < "$out/devices.json")"
IFS=$'\t' read -r runtime device_type <<< "$selection"
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Info.plist")
platform=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleSupportedPlatforms:0' "$app/Info.plist")
[[ "$platform" == iPhoneSimulator ]]
source "$script_dir/verify_apple_binary.sh"
verify_apple_arch "$app/$executable" "$(uname -m)" | tee "$out/architecture.txt"
udid="$(xcrun simctl create "Venera CI smoke $$" "$device_type" "$runtime")"
cleanup() {
  local result=$?
  trap - EXIT
  xcrun simctl spawn "$udid" log show --last 5m --style compact --predicate "process == '$executable'" > "$out/app.log" 2>&1 || true
  xcrun simctl io "$udid" screenshot "$out/final.png" >/dev/null 2>&1 || true
  xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  xcrun simctl delete "$udid" >/dev/null 2>&1 || true
  exit "$result"
}
trap cleanup EXIT
printf 'device=%s\nbundle=%s\nplatform=%s\nruntime=%s\n' "$udid" "$bundle" "$platform" "$runtime" > "$out/simulator.txt"
# Boot the fresh simulator created exclusively for this test.
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$app"
xcrun simctl launch --terminate-running-process "$udid" "$bundle" | tee "$out/launch.txt"
pid="$(awk -F ': ' 'NF == 2 && $2 ~ /^[0-9]+$/ {print $2}' "$out/launch.txt")"
[[ "$pid" =~ ^[0-9]+$ ]]
# Require the same launched process to stay alive, not just a successful simctl exit.
for attempt in 1 2 3; do
  sleep 10
  xcrun simctl spawn "$udid" launchctl list > "$out/processes-$attempt.txt"
  awk -v pid="$pid" -v bundle="$bundle" '$1 == pid && index($0, bundle) {found=1} END {exit !found}' "$out/processes-$attempt.txt"
done
xcrun simctl io "$udid" screenshot "$out/launch.png"
echo "PASS: fresh simulator install and launch; process alive for 30 seconds." | tee "$out/result.txt"
