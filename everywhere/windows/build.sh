#!/usr/bin/env bash
# Builds the installer for Windows on a Mac or on Linux. It needs Go, pnpm, Python and makensis.
#
#   build.sh FOLDER          FOLDER/Hilltop-Setup-X.exe is what people download
#
# VERSION names another version than the Mac's. SCREENS=ready takes ui/dist as it is.
# UPDATE_KEY is whose signature newer versions have. Without it, the app doesn't update itself.
set -euo pipefail
[[ -n "${1:-}" && ! -e "$1/Hilltop.exe" ]] || { echo 'Name a fresh folder' >&2; exit 1; }
mkdir -p "$1"; out=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."
source ../packaging/macos/version.env
version=${VERSION:-$HILLTOP_VERSION}
[[ "$version" =~ ^[0-9]+(\.[0-9]+){2,3}$ ]] || { echo 'Invalid version' >&2; exit 1; }

[[ "${SCREENS:-}" == ready ]] || (cd ui && pnpm install --frozen-lockfile && pnpm build)
flags="-s -w -X github.com/marcus/hilltop/internal/meet/client.DefaultServer=$HILLTOP_SERVER"
export CGO_ENABLED=0 GOOS=windows GOARCH=amd64

# Go puts a .syso beside the source into the program.
made=(rsrc_windows_amd64.syso ../cmd/hilltop/rsrc_windows_amd64.syso)
trap 'rm -f "${made[@]}"' EXIT
cp windows/hilltop.ico "$out/hilltop.ico"
resources() {
  python3 windows/resources.py "$version" "$1" hilltop.ico "$out/resources.json"
  (cd "$2" && env -u GOOS -u GOARCH go run github.com/tc-hib/go-winres@v0.3.3 make --arch amd64 --in "$out/resources.json" --out rsrc)
  rm "$out/resources.json"
}
resources Hilltop .
resources 'The hilltop command' ../cmd/hilltop
go build ${TAGS:+-tags "$TAGS"} -trimpath -buildvcs=false -ldflags "$flags -H windowsgui -X main.version=$version -X main.updateKey=${UPDATE_KEY:-}${NEWEST:+ -X main.newest=$NEWEST}" -o "$out/Hilltop.exe" .
# The command comes along, for agents on the same computer.
(cd .. && go build -trimpath -buildvcs=false -ldflags "$flags" -o "$out/command.exe" ./cmd/hilltop)

cat THIRD_PARTY_NOTICES.md ../THIRD_PARTY_NOTICES.md > "$out/THIRD_PARTY_NOTICES.txt"; cp ../LICENSE "$out/LICENSE.txt"
IFS=. read -r a b c d <<< "$version"
makensis -V2 -INPUTCHARSET UTF8 -DVERSION="$version" -DNUMBER="$a.$b.$c.${d:-0}" -DFROM="$out" -DOUT="$out/Hilltop-Setup-$version.exe" windows/installer.nsi
