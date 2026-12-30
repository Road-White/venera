#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 2 ]]; then
  echo "Usage: $0 <apk-artifact-dir> <evidence-dir>" >&2
  exit 2
fi
apks="$1"
out="$2"
mkdir -p "$out"
name="$(cat "$apks/emulator-apk.txt")"
[[ "$name" == *-x86_64.apk && "$name" != */* ]]
apk="$apks/$name"
[[ -f "$apk" ]]
package=com.github.wgh136.venera
# Use only the emulator port set by the workflow, never a connected physical device.
export ANDROID_SERIAL=emulator-5554
adb wait-for-device
[[ "$(adb shell getprop ro.kernel.qemu | tr -d '\r')" == 1 ]]
cleanup() {
  local result=$?
  trap - EXIT
  adb logcat -d -v threadtime > "$out/logcat.txt" 2>&1 || true
  adb exec-out screencap -p > "$out/final.png" 2>/dev/null || true
  exit "$result"
}
trap cleanup EXIT
adb shell getprop ro.build.version.sdk | tee "$out/api-level.txt"
adb shell getprop ro.product.cpu.abi | tee "$out/abi.txt"
grep -q x86_64 "$out/abi.txt"
# The emulator action already sends MENU. Never inject a second key during boot.
timeout 420s python3 scripts/android_ci_readiness.py "$out"
adb logcat -d -v threadtime > "$out/preinstall-logcat.txt"
adb logcat -c
adb install "$apk" | tee "$out/install.txt"
grep -q '^Success' "$out/install.txt"
adb shell dumpsys package "$package" > "$out/installed-package.txt"
adb shell am start -W -n "$package/.MainActivity" | tee "$out/launch.txt"
grep -q '^Status: ok' "$out/launch.txt"
pid="$(adb shell pidof "$package" | tr -d '\r')"
[[ "$pid" =~ ^[0-9]+$ ]]
for attempt in 1 2 3; do
  sleep 10
  [[ "$(adb shell pidof "$package" | tr -d '\r')" == "$pid" ]]
  adb shell dumpsys activity activities > "$out/activity-$attempt.txt"
  grep -E '(topResumedActivity|mResumedActivity)' "$out/activity-$attempt.txt" | grep -F "$package/"
done
adb exec-out screencap -p > "$out/launch.png"
[[ -s "$out/launch.png" ]]
adb shell uiautomator dump /sdcard/venera_ci_window.xml && adb pull /sdcard/venera_ci_window.xml "$out/window.xml" || true
echo "PASS: installed test-signed release APK on x86_64 Android emulator; same process foreground for 30 seconds." | tee "$out/result.txt"
