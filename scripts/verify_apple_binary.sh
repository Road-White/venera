#!/usr/bin/env bash
# Source from macOS package and simulator scripts. Apple lipo requires the
# input file before -verify_arch; placing it after the arch list parses the
# filename as an additional architecture on Xcode 26.
verify_apple_arch() {
  local binary="$1" arch="$2"
  [[ -f "$binary" ]] || { echo "Missing app executable: $binary" >&2; return 1; }
  lipo "$binary" -archs || return
  lipo "$binary" -verify_arch "$arch"
}

verify_unsigned_candidate() {
  local app="$1" report="$2"
  [[ ! -e "$app/embedded.mobileprovision" ]] || {
    echo "Unexpected embedded provisioning profile" >&2
    return 1
  }
  if codesign -dv --verbose=4 "$app" > "$report" 2>&1; then
    grep -Fxq 'Signature=adhoc' "$report" || {
      echo "Unexpected non-ad-hoc application signature" >&2
      return 1
    }
    echo "Ad-hoc signature only; requires personal resigning." | tee -a "$report"
  else
    grep -Fq 'code object is not signed at all' "$report" || {
      echo "Could not confirm application signature status" >&2
      return 1
    }
    echo "Unsigned application; requires personal signing." | tee -a "$report"
  fi
}
