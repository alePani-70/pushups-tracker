#!/usr/bin/env bash
# Verifies that the phone and watch APKs share the same signing certificate (required by
# the Wearable Data Layer). Usage:
#   wear/tool/verify_signing.sh [phone.apk] [watch.apk]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PHONE_APK="${1:-$ROOT/pushups_tracker/build/app/outputs/flutter-apk/app-release.apk}"
WATCH_APK="${2:-$ROOT/wear/app/build/outputs/apk/release/app-release.apk}"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"

if [[ ! -f "$PHONE_APK" ]]; then
  echo "Phone APK not found: $PHONE_APK" >&2
  echo "Build the phone release APK first (or pass its path as arg 1)." >&2
  exit 2
fi
if [[ ! -f "$WATCH_APK" ]]; then
  echo "Watch APK not found: $WATCH_APK" >&2
  echo "Run: (cd $ROOT/wear && ./gradlew :app:assembleRelease)" >&2
  exit 2
fi

APKSIGNER="$(find "$SDK/build-tools" -maxdepth 2 -name apksigner 2>/dev/null | sort -V | tail -1 || true)"
if [[ -z "$APKSIGNER" ]]; then
  echo "apksigner not found under $SDK/build-tools" >&2
  exit 2
fi

cert_sha() {
  "$APKSIGNER" verify --print-certs "$1" | sed -n 's/^Signer #1 certificate SHA-256 digest: //p' | head -1
}

PHONE_SHA="$(cert_sha "$PHONE_APK")"
WATCH_SHA="$(cert_sha "$WATCH_APK")"
echo "phone: $PHONE_APK"
echo "  SHA-256: $PHONE_SHA"
echo "watch: $WATCH_APK"
echo "  SHA-256: $WATCH_SHA"
if [[ -z "$PHONE_SHA" || -z "$WATCH_SHA" ]]; then
  echo "FAIL: could not read a signing certificate from one of the APKs" >&2
  exit 1
fi
if [[ "$PHONE_SHA" != "$WATCH_SHA" ]]; then
  echo "FAIL: signing certificates differ; the Data Layer will not connect." >&2
  exit 1
fi
echo "OK: same signing certificate."
