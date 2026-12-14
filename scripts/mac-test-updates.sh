#!/bin/bash
# Offline updater packaging contracts. Only private disposable fixture files change.
# No compilation, signing, keys, UI, brew invocation, install or network operations.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
[[ $# == 1 && -d "$1" ]] || { echo 'usage: mac-test-updates.sh PINNED_SPARKLE_DISTRIBUTION' >&2; exit 2; }
tools=$1
umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/hilltop-update-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
expect_failure() { if "$@" >"$work/refusal.log" 2>&1; then echo 'Expected refusal' >&2; exit 1; fi; }
framework="$tools/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
"$root/scripts/mac-verify-sparkle.sh" "$framework" >/dev/null
ditto "$framework" "$work/changed.framework"
printf 'changed' >> "$work/changed.framework/Versions/B/Sparkle"
expect_failure "$root/scripts/mac-verify-sparkle.sh" "$work/changed.framework"
mkdir "$work/release"
# Inert synthetic bytes and metadata test generation, never a notarization claim.
printf 'disposable archive fixture' > "$work/release/Hilltop-0.2.0-macos-arm64.zip"
printf '%s\n' '{"version":"0.2.0","archive":"Hilltop-0.2.0-macos-arm64.zip","signing":"release","publishable":true}' > "$work/release/package.json"
archive="$work/release/Hilltop-0.2.0-macos-arm64.zip"
"$root/scripts/mac-cask.sh" --archive "$archive" --homepage https://hilltop.opentangle.com/ \
    --url https://github.com/marcus/hilltop/releases/download/v0.2.0/Hilltop-0.2.0-macos-arm64.zip --output "$work/cask/hilltop.rb" > /dev/null
ruby -c "$work/cask/hilltop.rb" >/dev/null
# Interpret only the small generated DSL. Capture the preflight instead of invoking it.
ruby - "$work/cask/hilltop.rb" <<'RUBY'
class FixtureCask
  attr_reader :commands, :artifacts
  def initialize
    @commands = []; @artifacts = []
  end
  %i[version sha256 url name desc homepage depends_on].each { |m| define_method(m) { |*| } }
  def appdir = '/fixture/Apps with space'
  def app(value) = @artifacts.push([:app, value])
  def binary(value) = @artifacts.push([:binary, value])
  def preflight_steps(&block) = instance_eval(&block)
  def run(executable, **options)
    options[:args] = options.fetch(:args).map { |arg| arg.gsub("{{staged_path}}", "/fixture/staged copy") }
    @commands.push([executable, options])
  end
end
def cask(token, &block)
  raise 'wrong cask token' unless token == 'hilltop'
  fixture = FixtureCask.new
  fixture.instance_eval(&block)
  raise 'wrong helper path' unless fixture.artifacts.include?([:binary, '/fixture/Apps with space/Hilltop.app/Contents/Helpers/hilltop'])
  expected = [['/usr/bin/xattr', { args: ['-w', 'com.opentangle.Hilltop.install-channel', 'homebrew', '/fixture/staged copy/Hilltop.app'], sudo: false }]]
  raise 'unexpected preflight scope' unless fixture.commands == expected
end
load ARGV.fetch(0)
RUBY
expect_failure env -u SPARKLE_KEY_ACCOUNT -u SPARKLE_PUBLIC_KEY "$root/scripts/mac-appcast.sh" --archive "$archive" --tools "$tools" --output "$work/feed"
expect_failure "$root/scripts/mac-cask.sh" --archive "$archive" --homepage https://hilltop.opentangle.com/ --url https://example.org/latest/Hilltop-0.2.0-macos-arm64.zip --output "$work/latest/hilltop.rb"
printf '%s\n' '{"ok":true,"checks":["pinned-framework","tampered-framework-refused","cask-custom-appdir","managed-marker-scope","missing-key-refused","moving-url-refused"],"installed":false,"signed":false,"network":false}'
