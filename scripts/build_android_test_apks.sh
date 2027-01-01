#!/usr/bin/env bash
# Only use this disposable signing configuration on an isolated CI checkout.
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || -z "${RUNNER_TEMP:-}" ]]; then
  echo "This build helper is for an isolated GitHub Actions checkout." >&2
  exit 2
fi
[[ ! -e android/key.properties ]] || { echo "Refusing to overwrite existing signing config" >&2; exit 2; }
umask 077
out=android-test-apks
mkdir -p "$out"
secret_dir="$(mktemp -d "$RUNNER_TEMP/venera-ci-key.XXXXXX")"
cleanup() {
  rm -f android/key.properties
  rm -rf "$secret_dir"
}
trap cleanup EXIT
password="$(openssl rand -hex 24)"
keytool -genkeypair -storetype PKCS12 -keystore "$secret_dir/test.p12" \
  -storepass "$password" -keypass "$password" -alias ci-test \
  -keyalg RSA -keysize 2048 -validity 3650 -dname "CN=Venera Disposable CI Test"
printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=ci-test\nkeyPassword=%s\n' \
  "$secret_dir/test.p12" "$password" "$password" > android/key.properties
unset password
flutter pub get
if [[ "${VENERA_COMIC_CI_DIAGNOSTICS:-}" == true ]]; then
  flutter build apk --release --no-pub --dart-define=VENERA_COMIC_CI_DIAGNOSTICS=true
else
  flutter build apk --release --no-pub
fi
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:?Android SDK path is not set}}"
apksigner="$(find "$sdk/build-tools" -name apksigner -type f | sort -V | tail -1)"
[[ -n "$apksigner" && -x "$apksigner" ]]
aapt="$(dirname "$apksigner")/aapt"
[[ -x "$aapt" ]]
shopt -s nullglob
apks=(build/app/outputs/apk/release/*.apk)
(( ${#apks[@]} > 0 ))
for apk in "${apks[@]}"; do
  name="$(basename "$apk")"
  cp "$apk" "$out/$name"
  "$apksigner" verify --verbose --print-certs "$out/$name" > "$out/$name.signing.txt"
  "$aapt" dump badging "$out/$name" > "$out/$name.metadata.txt"
  grep -F "package: name='com.github.wgh136.venera'" "$out/$name.metadata.txt"
done
x86_apks=("$out"/*-x86_64.apk)
(( ${#x86_apks[@]} == 1 ))
grep -F "'x86_64'" "${x86_apks[0]}.metadata.txt"
printf '%s\n' "$(basename "${x86_apks[0]}")" > "$out/emulator-apk.txt"
printf '%s\n' 'Release-mode APKs signed with a disposable CI key; NOT an official or upgrade-compatible release.' > "$out/signing-type.txt"
(cd "$out" && sha256sum ./*.apk > SHA256SUMS && sha256sum --check SHA256SUMS)
