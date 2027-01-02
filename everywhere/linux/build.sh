#!/usr/bin/env bash
# Builds the app and the command for this kind of computer, laid out the way a package holds them.
#
#   build.sh FOLDER          FOLDER/usr is what gets installed
#   build.sh FOLDER X.deb    and the same as a package for Debian and Ubuntu
#
# VERSION names another version than the Mac's. SCREENS=ready takes ui/dist as it is.
set -euo pipefail
[[ -n "${1:-}" && ! -e "$1/usr" ]] || { echo 'Name a fresh folder' >&2; exit 1; }
mkdir -p "$1"; out=$(cd "$1" && pwd) deb=${2:-}
cd "$(dirname "$0")/.."
source ../packaging/macos/version.env
version=${VERSION:-$HILLTOP_VERSION}
[[ "$version" =~ ^[0-9]+(\.[0-9]+){2,3}$ ]] || { echo 'Invalid version' >&2; exit 1; }

[[ "${SCREENS:-}" == ready ]] || (cd ui && pnpm install --frozen-lockfile && pnpm build)
flags="-s -w -X github.com/marcus/hilltop/internal/meet/client.DefaultServer=$HILLTOP_SERVER"
mkdir -p "$out/usr/bin"
go build -trimpath -buildvcs=false -ldflags "$flags -X main.version=$version" -o "$out/usr/bin/hilltop-desktop" .
# The command comes along, for agents on the same computer.
(cd .. && CGO_ENABLED=0 go build -trimpath -buildvcs=false -ldflags "$flags" -o "$out/usr/bin/hilltop" ./cmd/hilltop)

put() { mkdir -p "$out/usr/share/$(dirname "$2")"; install -m 644 "$1" "$out/usr/share/$2"; }
put linux/com.marcusvorwaller.hilltop.desktop applications/com.marcusvorwaller.hilltop.desktop
put icon.png icons/hicolor/512x512/apps/com.marcusvorwaller.hilltop.png
put ../LICENSE doc/hilltop/copyright
put THIRD_PARTY_NOTICES.md doc/hilltop/THIRD_PARTY_NOTICES.md
put ../THIRD_PARTY_NOTICES.md doc/hilltop/THIRD_PARTY_NOTICES-command.md

[[ -n "$deb" ]] || exit 0
# Keep the repository and its key together. Removing the package removes
# the link too, so APT stops checking it. Only this source trusts the key.
mkdir -p "$out/etc/apt/sources.list.d" "$out/usr/share/hilltop"
sourcefile="$out/usr/share/hilltop/hilltop.sources"
cat > "$sourcefile" <<END
Types: deb
URIs: https://github.com/marcus/hilltop/releases/download/apt
Suites: /
Architectures: $(dpkg --print-architecture)
Signed-By:
END
sed -n '/^-----BEGIN PGP PUBLIC KEY BLOCK-----$/,/^-----END PGP PUBLIC KEY BLOCK-----$/p' ../site/arch.sh |
  sed 's/^$/./;s/^/ /' >> "$sourcefile"
ln -s /usr/share/hilltop/hilltop.sources "$out/etc/apt/sources.list.d/hilltop.sources"

mkdir "$out/DEBIAN"
cat > "$out/DEBIAN/control" <<END
Package: hilltop
Version: $version
Architecture: $(dpkg --print-architecture)
Maintainer: Hilltop contributors <contributors@hilltop.invalid>
Installed-Size: $(du -sk "$out/usr" | cut -f1)
Depends: libc6 (>= 2.34), libgtk-4-1 (>= 4.14), libwebkitgtk-6.0-4 (>= 2.44)
Recommends: pipewire-bin | pulseaudio-utils, sound-theme-freedesktop, gstreamer1.0-libav
Section: net
Priority: optional
Homepage: https://hilltop.opentangle.com
Description: Chat with people and agents
 Start a chat for what you're making, send a friend a link, and bring the
 agents you already use.
END
install -Dm644 linux/apparmor "$out/etc/apparmor.d/hilltop"
echo /etc/apparmor.d/hilltop > "$out/DEBIAN/conffiles"
cat > "$out/DEBIAN/postinst" <<'END'
#!/bin/sh
set -e
if [ "$1" = configure ] && aa-enabled --quiet 2>/dev/null; then apparmor_parser -r -T -W /etc/apparmor.d/hilltop || true; fi
END
chmod 755 "$out/DEBIAN/postinst"
dpkg-deb --root-owner-group -Zxz --build "$out" "$deb"
