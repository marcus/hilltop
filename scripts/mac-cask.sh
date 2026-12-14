#!/bin/bash
# Homebrew's Ruby DSL is generated from the exact archive digest, never a template URL.
set -euo pipefail
export HILLTOP_PACKAGE_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
exec ruby - "$@" <<'RUBY'
require 'digest'
require 'json'
require 'optparse'
require 'uri'
options = { output: File.join(ENV.fetch('HILLTOP_PACKAGE_ROOT'), 'dist/cask/hilltop.rb') }
parser = OptionParser.new do |p|
  p.banner = 'usage: mac-cask.sh --archive ZIP --homepage HTTPS [--url IMMUTABLE_HTTPS] [--output hilltop.rb]'
  p.on('--archive FILE') { |v| options[:archive] = v }
  p.on('--homepage URL') { |v| options[:homepage] = v }
  p.on('--url URL', 'Omit for a private file:// cask; HTTPS requires a release package') { |v| options[:url] = v }
  p.on('--output FILE') { |v| options[:output] = v }
  p.on('--help') { puts p; exit }
end
begin
  parser.parse!
  raise 'unexpected positional arguments' unless ARGV.empty?
  raise 'provide --archive and --homepage' unless options[:archive] && options[:homepage]
  def https_url(value)
    uri = URI.parse(value)
    raise 'expected HTTPS without credentials, query, fragment or interpolation' unless
      uri.is_a?(URI::HTTPS) && uri.host && uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil? &&
      !value.match?(/[\s\\"\x00-\x1f]/) && !value.include?('#{')
    uri
  end
  https_url(options[:homepage])
  archive = File.realpath(options[:archive])
  raise 'archive must be a ZIP file' unless File.file?(archive) && archive.end_with?('.zip')
  manifest = JSON.parse(File.read(File.join(File.dirname(archive), 'package.json')))
  version = manifest.fetch('version')
  raise 'invalid package version' unless version.match?(/\A\d+\.\d+\.\d+\z/)
  raise 'archive does not match package.json' unless manifest.fetch('archive') == File.basename(archive)
  if options[:url]
    uri = https_url(options[:url])
    raise 'HTTPS cask requires a signed, notarized release package' unless
      manifest['signing'] == 'release' && manifest['publishable'] == true
    raise 'use an explicit versioned ZIP URL, never latest' unless
      uri.path.end_with?('/' + File.basename(archive)) && uri.path.include?(version) && !uri.path.match?(/latest/i)
    url = options[:url]
  else
    url = 'file://' + URI::DEFAULT_PARSER.escape(archive, /[^a-zA-Z0-9\-._~\/]/)
  end
  output = File.expand_path(options[:output])
  raise 'output filename must be hilltop.rb' unless File.basename(output) == 'hilltop.rb'
  digest = Digest::SHA256.file(archive).hexdigest
  # JSON string quoting also quotes Ruby strings. Interpolation was refused above.
  cask = <<~CASK
    cask "hilltop" do
      version #{version.to_json}
      sha256 #{digest.to_json}

      url #{url.to_json}
      name "Hilltop"
      desc "Private conversations between people and project agents"
      homepage #{options[:homepage].to_json}

      depends_on arch: :arm64
      depends_on macos: :sonoma

      app "Hilltop.app"
      binary "\#{appdir}/Hilltop.app/Contents/Helpers/hilltop"

      # A non-sealed marker survives missing brew/receipts and custom prefixes.
      # It is applied again on every cask upgrade. It contains no identity or path.
      postflight do
        system_command "/usr/bin/xattr",
                       args: ["-w", "com.opentangle.Hilltop.install-channel", "homebrew", "\#{appdir}/Hilltop.app"],
                       sudo: false
      end
    end
  CASK
  require 'fileutils'
  FileUtils.mkdir_p(File.dirname(output), mode: 0700)
  File.open(output, File::WRONLY | File::CREAT | File::EXCL, 0600) { |f| f.write(cask) }
  puts JSON.generate(cask: output, version: version, sha256: digest, local: options[:url].nil?)
rescue StandardError => e
  warn "mac-cask: #{e.message}"
  exit 2
end
RUBY
