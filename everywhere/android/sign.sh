#!/usr/bin/env bash
# Signs an Android APK with a base64-encoded PEM private key and certificate read from standard input.
# Nothing sensitive goes on a command line or in a log.
#
#   sign.sh UNSIGNED.apk SIGNED.apk
set -euo pipefail
[[ $# -eq 2 && -f "$1" ]] || { echo 'Usage: sign.sh UNSIGNED.apk SIGNED.apk' >&2; exit 1; }
in=$1
out=$2
dir=$(cd "$(dirname "$0")" && pwd)
sdk="${ANDROID_HOME:-}"
if [[ ! -d "$sdk/build-tools" && -d "$HOME/Library/Android/sdk/build-tools" ]]; then
  sdk="$HOME/Library/Android/sdk"
fi
tools_ver=$(sed -n "s/.*buildToolsVersion *= *'\([^']*\)'.*/\1/p" "$dir/build.gradle")
tools="$sdk/build-tools/$tools_ver"
[[ -x "$tools/apksigner" && -x "$tools/zipalign" ]] || { echo "Missing Android build-tools $tools_ver under $sdk" >&2; exit 1; }

umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Decode the key material into a private temp directory; never log or echo it.
python3 -c 'import base64, sys; sys.stdout.buffer.write(base64.b64decode(sys.stdin.read()))' > "$tmp/bundle.pem"
openssl pkcs8 -topk8 -nocrypt -in "$tmp/bundle.pem" -outform DER -out "$tmp/key.pk8" 2>/dev/null
openssl x509 -in "$tmp/bundle.pem" -out "$tmp/cert.pem" 2>/dev/null

aligned="$in"
if ! "$tools/zipalign" -c -P 16 4 "$in" >/dev/null 2>&1; then
  aligned="$tmp/aligned.apk"
  "$tools/zipalign" -f -P 16 4 "$in" "$aligned"
fi

"$tools/apksigner" sign \
  --min-sdk-version 29 \
  --v4-signing-enabled=false \
  --key "$tmp/key.pk8" \
  --cert "$tmp/cert.pem" \
  --in "$aligned" \
  --out "$out"

"$tools/apksigner" verify --min-sdk-version 29 "$out"
chmod 0644 "$out"
