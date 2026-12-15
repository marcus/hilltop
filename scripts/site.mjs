// Build a static release or a preview with no download links. No package install.
import { readdirSync, readFileSync as read, writeFileSync as write, mkdirSync, renameSync, mkdtempSync, rmSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { fileURLToPath } from 'node:url'
import { join } from 'node:path'
import assert from 'node:assert/strict'

const root = fileURLToPath(new URL('../', import.meta.url))
const [mode = 'preview', output = 'dist/site', feed] = process.argv.slice(2)
assert(['release', 'preview'].includes(mode), 'Use preview or release')
const source = path => read(join(root, 'site', path))
const projectText = path => read(join(root, path), 'utf8')
const release = projectText('packaging/macos/version.env')
const build = release.match(/^HILLTOP_BUILD=(\d+)$/m)[1]
const version = release.match(/^HILLTOP_VERSION=(\d+\.\d+\.\d+)$/m)[1]
const releases = 'https://github.com/marcus/hilltop/releases'
const tag = `${releases}/tag/v${version}`
const base = `${releases}/download/v${version}`
const download = `${base}/Hilltop-${version}-macos-arm64.zip`
const linux = `${base}/hilltop-${version}-linux-amd64`

// The two summaries are written for each release. Substituting a template
// version here would let last release’s advice pass without a fresh look.
const readme = projectText('README.md')
// Public instructions describe the hosted link flow. Sender setup is separate.
function checkInvitations(text, page) {
  assert.doesNotMatch(text, /\.hill+top(?![\w-]|\.\w)|\binvit(?:ation|e) files?\b/i,
    'Use private invitation links in ' + page)
}
checkInvitations(readme, 'README.md')
for (const name of readdirSync(join(root, 'docs/guides/active'))) {
  if (name.endsWith('.md')) checkInvitations(projectText('docs/guides/active/' + name), name)
}
const linuxGuide = projectText('docs/guides/active/linux.md')
const distribution = projectText('docs/guides/active/distribution.md')
assert(readme.includes(`## What’s new in ${version}\n`) && readme.includes(`(${tag})`),
  'Review README.md and update the release summary and notes link for ' + version)
assert(linuxGuide.includes(`(${tag})`) && linuxGuide.includes(`base=${base}\n`) &&
  linuxGuide.includes(`name=hilltop-${version}-linux-amd64\n`), 'Update the Linux guide download instructions for ' + version)
assert(distribution.includes(`Hilltop ${version} (build ${build})`) && distribution.includes(download),
  'Update the distribution guide for ' + version + ' build ' + build)
for (const [, path] of readme.matchAll(/\]\((docs\/[^)#]+)(?:#[^)]*)?\)/g)) projectText(path)

const assets = new Map()
function add(name, bytes) {
  const hash = createHash('sha256').update(bytes).digest('hex').slice(0, 12)
  assets.set(name, { bytes, path: name + '?v=' + hash })
}
for (const name of ['site.js', 'site.css', 'icon.svg', 'icon-180.png', 'icon-192.png', 'icon-512.png', 'favicon.ico', 'preview.png', 'valley.webp']) {
  add(name, source(name))
}
assert(!/border-(left|inline-start)\s*:/.test(String(source('site.css'))), 'Use spacing instead of accent stripes')
const render = (text, prefix = '') => String(text).replace(
  /<!-- (release|preview) -->([\s\S]*?)<!-- \/\1 -->/g,
  (_, section, body) => section === mode ? body : ''
).replace(/\{\{([^}]+)\}\}/g, (_, key) => {
  if (/^icon:[a-z-]+$/.test(key)) {
    return String(source('icons/' + key.slice(5) + '.svg')).replace('<svg ', '<svg aria-hidden="true" ')
  }
  if (['conversation', 'trust', 'steps'].includes(key)) return render(source(key + '.html'), prefix)
  if (key === 'version') return version
  if (key === 'download') return download
  if (key === 'linux') return linux
  assert(assets.has(key), 'Unknown asset ' + key)
  return (key === "preview.png" ? "" : prefix) + assets.get(key).path
})
add('manifest.json', render(source('manifest.json')))
JSON.parse(assets.get('manifest.json').bytes)
for (const [sourceName, outputName, prefix] of [
  ['index.html', 'index.html', ''], ['invite.html', 'invite/index.html', '../']
]) {
  const html = render(source(sourceName), prefix)
  checkInvitations(html, sourceName)
  assert(html.includes(`What’s new in ${version}?`), 'Review site/steps.html for ' + version)
  if (mode === 'release') {
    assert(html.includes(`href="${tag}"`), 'Missing release notes in ' + sourceName)
    for (const [, path] of html.matchAll(/href="https:\/\/github\.com\/marcus\/hilltop\/blob\/main\/(docs\/[^"#]+)(?:#[^"]*)?"/g)) projectText(path)
  }
  if (mode === 'preview') assert(!html.includes('github.com/'))
  assert(!html.includes('{{') && !html.includes('<!-- release -->'))
  assert.equal(html.includes(download), mode === 'release')
  assert.equal(html.includes('brew install --cask marcus/tap/hilltop'), mode === 'release' && !prefix)
  assert.equal(html.includes(linux), mode === 'release')
  assert.equal(html.includes(linux + '.sha256'), mode === 'release')
  assert.equal(html.includes('hilltop://open-invitation'), mode === 'release' && !!prefix)
  assert(html.includes('End-to-end encrypted') && !html.includes('Personal, encrypted, revocable'))
  for (const [, id] of html.matchAll(/(?:href="#|data-copy=")([^"]+)"/g)) assert(html.includes('id="' + id + '"'), id)
  add(outputName, html)
}
if (mode === 'release') {
  assert(feed, 'Provide the verified appcast.xml from mac-appcast.sh')
  const xml = read(feed)
  assert(String(xml).includes('url="' + download + '"') && String(xml).includes('sparkle:edSignature='), 'Wrong enclosure')
  add('appcast.xml', xml)
}
const dir = join(output, '..')
mkdirSync(dir, {recursive:true})
const staged = mkdtempSync(join(dir, '.site-'))
try {
  mkdirSync(join(staged, 'invite'))
  for (const [name, file] of assets) write(join(staged, name), file.bytes)
  renameSync(staged, output)
} finally {
  rmSync(staged, {force:true, recursive:true})
}
console.log(JSON.stringify({mode, version, output, files:assets.size, download:mode === 'release' ? download : null}))
