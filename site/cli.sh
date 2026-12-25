#!/bin/bash
# Installs the hilltop command by itself, without the app: https://hilltop.opentangle.com
#
#   curl -fsSL https://hilltop.opentangle.com/cli.sh | bash
#
# It goes to ~/.local/bin/hilltop and needs no password. Run this again to update it.
# To undo it, delete that file.
set -euo pipefail

main() {
  local version={{version}} from={{files}} to="$HOME/.local/bin" app=/Applications/Hilltop.app/Contents/Helpers/hilltop file sums tmp
  [ -x "$app" ] || app=/usr/bin/hilltop
  case "$(uname -s) $(uname -m)" in
    'Linux x86_64') file=hilltop-$version-linux-amd64 sums=$file.sha256 ;;
    'Linux aarch64' | 'Linux arm64') file=hilltop-$version-linux-arm64 sums=$file.sha256 ;;
    'Darwin arm64') file=Hilltop-$version-macos-arm64.zip sums=SHA256SUMS ;;
<!-- windows -->    MINGW* | MSYS* | CYGWIN*) echo 'On Windows the command comes with the app. In PowerShell: irm https://hilltop.opentangle.com/windows.ps1 | iex' >&2; exit 1 ;;
<!-- /windows -->    *) echo 'Hilltop needs a Mac with Apple silicon, or Linux on x86-64 or ARM64.' >&2; exit 1 ;;
  esac
  mkdir -p "$to"
  if [ -x "$app" ]; then
    # The app has the command too, and keeps it up to date.
    ln -sf "$app" "$to/hilltop"
  else
    tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT; cd "$tmp"
    echo "Downloading Hilltop $version"
    curl -fsSLO "$from/$file"; curl -fsSLO "$from/$sums"
    grep " [ *]*$file\$" "$sums" | if command -v sha256sum >/dev/null; then sha256sum -c - >/dev/null; else shasum -a 256 -c - >/dev/null; fi
    if [ "${file##*.}" = zip ]; then
      unzip -qj "$file" Hilltop.app/Contents/Helpers/hilltop; codesign --verify --strict hilltop
    else
      mv "$file" hilltop
    fi
    chmod 755 hilltop; mv -f hilltop "$to/.hilltop.new"; mv -f "$to/.hilltop.new" "$to/hilltop"
  fi
  echo "The command is at $to/hilltop."
  case ":$PATH:" in
    *":$to:"*) echo 'Start with: hilltop --help' ;;
    *) echo "To type just hilltop, add this line to your shell's settings: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
  esac
}
main
