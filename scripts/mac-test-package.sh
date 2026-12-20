#!/bin/bash
# Offline staging proof. Never compiles, installs, launches the fixture, or contacts Apple.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
fixture=${MAC_TEST_BINARY:-"$root/bin/hilltop"}
[[ -f "$fixture" && -x "$fixture" ]] || { echo 'Set MAC_TEST_BINARY to an existing macOS arm64 executable with remapped build paths; it will never be run.' >&2; exit 2; }
command -v brew >/dev/null || { echo 'Homebrew is required for its offline cask parser.' >&2; exit 2; }
framework=${MAC_TEST_SPARKLE_FRAMEWORK:-}
[[ -d "$framework" ]] || { echo 'Set MAC_TEST_SPARKLE_FRAMEWORK to the pinned upstream Sparkle.framework.' >&2; exit 2; }
source "$root/packaging/macos/version.env"
export VERSION=$HILLTOP_VERSION BUILD_NUMBER=$HILLTOP_BUILD
work=$(mktemp -d "${TMPDIR:-/tmp}/hilltop-package-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd -P)
expect_failure() {
    if "$@" >"$work/refusal.log" 2>&1; then
        echo 'Expected a refused packaging request' >&2; exit 1
    fi
}
package="$work/a space #demo"
"$root/scripts/mac-package.sh" local --app-binary "$fixture" --helper-binary "$fixture" --updater-binary "$fixture" --sparkle-framework "$framework" --output "$package" >"$work/result.json"
archive="$package/Hilltop-${VERSION}-macos-arm64-local-adhoc.zip"
[[ "$(plutil -extract CFBundleIdentifier raw "$package/Hilltop.app/Contents/Info.plist")" == com.opentangle.Hilltop ]]
[[ "$(plutil -extract LSMinimumSystemVersion raw "$package/Hilltop.app/Contents/Info.plist")" == 14.0 ]]
(cd "$package" && shasum -a 256 -c SHA256SUMS >&2)
[[ $(plutil -extract HilltopUpdatesEnabled raw "$package/Hilltop.app/Contents/Info.plist") == false ]]
[[ -f "$package/Hilltop.app/Contents/Resources/Sparkle-LICENSE" ]]
for sound in hilltop-{chirp,marimba,glass,pebble,bell}.caf; do
    cmp "$root/mac/Sources/HilltopMeet/Sounds/$sound" "$package/Hilltop.app/Contents/Resources/$sound"
done
for art in {valley,sky}-{day,night}.webp; do
    cmp "$root/mac/Sources/HilltopMeet/Art/$art" "$package/Hilltop.app/Contents/Resources/$art"
done
[[ "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$package/Hilltop.app/Contents/Info.plist")" == hilltop ]]
[[ -f "$package/Hilltop.app/Contents/Frameworks/Sparkle.framework/Sparkle" ]]
[[ -z "$(xattr -lr "$package/Hilltop.app")" ]]
ditto -x -k "$archive" "$work/check"
contents="$work/check/Hilltop.app/Contents"
for executable in "$contents/MacOS/Hilltop" "$contents/MacOS/HilltopUpdate" "$contents/Helpers/hilltop"; do
    [[ $(stat -f '%Lp' "$executable") == 755 ]] || { echo "Missing shared executable permissions" >&2; exit 1; }
done
[[ $(stat -f '%Lp' "$contents/_CodeSignature/CodeResources") == 644 ]] || { echo "Missing shared signature permissions" >&2; exit 1; }
expect_failure "$root/scripts/mac-package.sh" local --app-binary "$fixture" --helper-binary "$fixture" --updater-binary "$fixture" --sparkle-framework "$framework" --output "$package"
expect_failure "$root/scripts/mac-package.sh" local --app-binary "$fixture" --output "$work/missing-helper"
expect_failure env -u SIGN_IDENTITY -u NOTARY_PROFILE "$root/scripts/mac-package.sh" release --app-binary "$fixture" --helper-binary "$fixture" --updater-binary "$fixture" --sparkle-framework "$framework" --output "$work/unsigned-release"
expect_failure env VERSION=invalid "$root/scripts/mac-package.sh" local --output "$work/invalid-version"
"$root/scripts/mac-cask.sh" --archive "$archive" --homepage https://example.org/hilltop/ --output "$work/local/hilltop.rb" >"$work/cask.json"
ruby -c "$work/local/hilltop.rb" >&2
expect_failure "$root/scripts/mac-cask.sh" --archive "$archive" --homepage https://example.org/hilltop/ --output "$work/local/hilltop.rb"
expect_failure "$root/scripts/mac-cask.sh" --archive "$archive" --homepage https://example.org/hilltop/ --url https://example.org/releases/Hilltop-${VERSION}-macos-arm64-local-adhoc.zip --output "$work/not-release/hilltop.rb"
expect_failure "$root/scripts/mac-cask.sh" --archive "$archive" --homepage 'https://example.org/#{invalid}' --output "$work/unsafe/hilltop.rb"
# Check HTTPS generation with synthetic metadata, not a claim of real notarization.
mkdir "$work/release-fixture"
cp "$archive" "$work/release-fixture/Hilltop-${VERSION}-macos-arm64.zip"
printf '{"version":"%s","archive":"Hilltop-%s-macos-arm64.zip","signing":"release","publishable":true}\n' "$VERSION" "$VERSION" > "$work/release-fixture/package.json"
"$root/scripts/mac-cask.sh" --archive "$work/release-fixture/Hilltop-${VERSION}-macos-arm64.zip" --homepage https://example.org/hilltop/ --url https://example.org/releases/${VERSION}/Hilltop-${VERSION}-macos-arm64.zip --output "$work/https/hilltop.rb" > /dev/null
expect_failure "$root/scripts/mac-cask.sh" --archive "$work/release-fixture/Hilltop-${VERSION}-macos-arm64.zip" --homepage https://example.org/hilltop/ --url https://example.org/latest/Hilltop-${VERSION}-macos-arm64.zip --output "$work/latest/hilltop.rb"
# Homebrew 7 requires a tap for `brew info/install`; parse content offline instead.
HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 brew ruby -e '
  require "cask/cask_loader"
  require "digest"
  config = Cask::Config.new(explicit: { appdir: Pathname.new(ARGV.fetch(2)) })
  [ARGV.fetch(0), ARGV.fetch(1)].each do |file|
    cask = Cask::CaskLoader.from_content(File.read(file), config: config)
    data = cask.to_h
    raise "wrong token/version" unless data["token"] == "hilltop" && data["version"] == ARGV.fetch(4)
    raise "missing checksum" unless data["sha256"].to_s.match?(/\A[0-9a-f]{64}\z/)
    binary = data["artifacts"].find { |a| a.key?(:binary) }.fetch(:binary).first.to_s
    raise "binary ignores appdir" unless binary == "#{ARGV.fetch(2)}/Hilltop.app/Contents/Helpers/hilltop"
  end
  local = Cask::CaskLoader.from_content(File.read(ARGV.fetch(0)), config: config)
  raise "wrong digest" unless local.sha256.to_s == Digest::SHA256.file(ARGV.fetch(3)).hexdigest
  raise "unescaped file URL" unless local.url.to_s.include?("%20") && local.url.to_s.include?("%23")
  raise "unsafe archive entry" unless IO.popen(["unzip", "-Z1", ARGV.fetch(3)], &:read).lines.all? { |s| s.start_with?("Hilltop.app/") && !s.include?("../") }
' -- "$work/local/hilltop.rb" "$work/https/hilltop.rb" "$work/Applications" "$archive" "$VERSION"
printf '%s\n' '{"ok":true,"checks":["bundle","ad-hoc-signatures","zip-round-trip","shared-permissions","digest","cask-local","cask-https-fixture","custom-appdir","refusals"],"compiled":false,"installed":false,"notarized":false}'
