#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
[[ $# == 1 ]] || { echo 'usage: mac-verify-sparkle.sh Sparkle.framework' >&2; exit 2; }
exec ruby - "$root/packaging/macos/sparkle-framework.json" "$1" <<'RUBY'
require 'json'
require 'digest'
require 'find'
expected = JSON.parse(File.read(ARGV[0]))
root = File.expand_path(ARGV[1])
actual = {}
Find.find(root) do |path|
  next if path == root
  relative = path.delete_prefix(root + '/')
  if File.symlink?(path)
    actual[relative] = { 'link' => File.readlink(path) }
  elsif File.file?(path)
    actual[relative] = { 'sha256' => Digest::SHA256.file(path).hexdigest }
  end
end
abort 'Sparkle framework differs from the checksum-pinned upstream release' unless actual == expected
puts '{"sparkleVerified":true}'
RUBY
