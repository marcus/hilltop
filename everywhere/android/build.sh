#!/usr/bin/env bash
# Builds an unsigned Android release APK (or AAB for Google Play). Needs Go, pnpm, Java 21 and the Android SDK.
#
#   build.sh FOLDER          FOLDER/Hilltop-X.Y.Z-unsigned.apk (or .aab with FORMAT=aab)
#
# VERSION names another version than the Mac's. BUILD sets Android's versionCode.
# ABI defaults to arm64-v8a. SCREENS=ready takes ui/dist as it is.
# UPDATE_KEY is whose signature newer versions have. Without it, or with PLAY=1, the app doesn't update itself.
set -euo pipefail
[[ -n "${1:-}" ]] || { echo 'Name an output folder' >&2; exit 1; }
mkdir -p "$1"; out=$(cd "$1" && pwd)
dir=$(cd "$(dirname "$0")" && pwd)
cd "$dir"
source ../../packaging/macos/version.env
source ./version.env

version=${VERSION:-$HILLTOP_VERSION}
build=${BUILD:-$((HILLTOP_ANDROID_BUILD > 0 ? HILLTOP_ANDROID_BUILD : 1))}
abi=${ABI:-arm64-v8a}
server=${SERVER:-$HILLTOP_SERVER}
format=${FORMAT:-apk}
play=${PLAY:-0}

[[ "$version" =~ ^[0-9]+(\.[0-9]+){2,3}$ ]] || { echo 'Invalid version' >&2; exit 1; }
[[ "$build" =~ ^[1-9][0-9]*$ ]] || { echo 'Invalid build number' >&2; exit 1; }
[[ "$format" == apk || "$format" == aab ]] || { echo 'FORMAT must be apk or aab' >&2; exit 1; }
[[ "$play" == 0 || "$play" == 1 ]] || { echo 'PLAY must be 0 or 1' >&2; exit 1; }

if [[ ! -d "${ANDROID_HOME:-}/build-tools" && -d "$HOME/Library/Android/sdk/build-tools" ]]; then
  ANDROID_HOME="$HOME/Library/Android/sdk"
fi
export ANDROID_HOME ANDROID_SDK_ROOT="$ANDROID_HOME"

if [[ "${SCREENS:-}" != ready ]]; then
  (cd ../ui && pnpm install --frozen-lockfile && pnpm build)
fi

args=(
  --no-daemon
  "-Pabi=$abi"
  "-Pserver=$server"
  "-PversionName=$version"
  "-PversionCode=$build"
  "-Pscreens=ready"
  "-PfcmProject=$FCM_PROJECT"
  "-PfcmApp=$FCM_APP"
  "-PfcmKey=$FCM_KEY"
  "-PfcmSender=$FCM_SENDER"
)
if [[ "$play" == 1 ]]; then
  args+=("-Pplay=true")
else
  [[ -n "${UPDATE_KEY:-}" ]] && args+=("-PupdateKey=$UPDATE_KEY")
  [[ -n "${NEWEST:-}" ]] && args+=("-Pnewest=$NEWEST")
fi

if [[ "$format" == aab ]]; then
  ./gradlew "${args[@]}" bundleRelease
  cp build/outputs/bundle/release/Hilltop-release.aab "$out/Hilltop-$version.aab"
else
  ./gradlew "${args[@]}" assembleRelease
  cp build/outputs/apk/release/Hilltop-release-unsigned.apk "$out/Hilltop-$version-unsigned.apk"
fi
