#!/bin/bash
# Puts Hilltop on Omarchy or Arch: curl -fsSL https://hilltop.opentangle.com/arch.sh | bash
#
# It asks for your password, because it changes three things on your system:
#   1. pacman trusts the key that Hilltop's packages are signed with
#   2. pacman looks for them in Hilltop's repository, in /etc/pacman.d/hilltop.conf
#   3. the package hilltop is installed
# From then on, Hilltop updates with the rest of your system. Running this again does no harm.
# To undo it: https://github.com/marcus/hilltop/blob/main/docs/guides/active/using-hilltop.md#on-linux
set -euo pipefail

key=78781959FF46D988E9A8AE007B19F705D86EBB98
list=/etc/pacman.d/hilltop.conf

# All of it is read before any of it runs.
main() {
  command -v pacman > /dev/null || stop "This is for Omarchy and Arch. For other systems, see https://hilltop.opentangle.com/#linux"
  case $(uname -m) in x86_64 | aarch64) ;; *) stop "Hilltop runs on 64-bit Intel, AMD and ARM computers." ;; esac
  ((EUID)) || stop "Run this as yourself. It asks for your password when it needs it."

  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  cat > "$work/key" << 'KEY'
-----BEGIN PGP PUBLIC KEY BLOCK-----

mDMEay4OzhYJKwYBBAHaRw8BAQdAPm5qQ8Wy742H9rY1sYmo2WMy4dR0+K8sRt3S
5bcvmNq0EEhpbGx0b3AgcGFja2FnZXOIkAQTFgoAOBYhBHh4GVn/RtmI6aiuAHsZ
9wXYbruYBQJrLg7OAhsDBQsJCAcCBhUKCQgLAgQWAgMBAh4BAheAAAoJEHsZ9wXY
bruYPKUA/3MBWcqCH75R0rdB7YgS8zOrsMjF81Bi6Klpo4hdmApRAP0ZUmKYowzw
HV/XsdvY4NsGGzYVH/X50tFRVVnhcrwfBw==
=I2+U
-----END PGP PUBLIC KEY BLOCK-----
KEY
  # What Omarchy or Arch says about signatures may change. Hilltop's packages are always signed.
  cat > "$work/list" << 'LIST'
[hilltop]
SigLevel = Required DatabaseOptional
Server = https://github.com/marcus/hilltop/releases/download/arch-$arch
LIST

  sudo pacman-key --add "$work/key" 2> /dev/null
  sudo pacman-key --lsign-key "$key" > /dev/null 2>&1
  sudo install -m 644 "$work/list" "$list"
  includes | sudo bash
  # Omarchy writes /etc/pacman.conf anew when you change its channel, and then runs what is here.
  if [[ -d /usr/share/omarchy ]]; then
    hooks=~/.config/omarchy/hooks/pre-refresh-pacman.d
    mkdir -p "$hooks"
    { echo '# Keeps Hilltop in /etc/pacman.conf. From hilltop.opentangle.com/arch.sh'; echo "sudo bash << 'ROOT'"; includes; echo ROOT; } > "$hooks/hilltop"
  fi

  # Only Hilltop's list is fetched. A newer list of everything else would ask for an update of everything else.
  { echo '[options]'; echo 'Architecture = auto'; echo "Include = $list"; } > "$work/only"
  sudo pacman --config "$work/only" -Sy
  sudo pacman -S --needed --noconfirm hilltop
  echo
  echo "Hilltop is installed. Open it from your apps. It updates with the rest of your system."
}

includes() { echo "[[ ! -f $list ]] || grep -qxF 'Include = $list' /etc/pacman.conf || printf '\nInclude = $list\n' >> /etc/pacman.conf"; }
stop() { echo "$1" >&2; exit 1; }

main
