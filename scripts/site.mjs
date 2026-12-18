// Build a static release or a preview with no download links. No package install.
//
//   node scripts/site.mjs preview|release OUTPUT [FEED] [--next]
//
// README.next.md holds the README for the meeting place. While it exists, this builds the 0.7.0
// site and --next builds the new one for a look. Moving it over README.md is the switch: from
// then on this builds the new site, with every release check. See docs/guides/active/website.md.
import { existsSync, readdirSync, readFileSync as read, writeFileSync as write, mkdirSync, renameSync, mkdtempSync, rmSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'
import assert from 'node:assert/strict'
import { runInNewContext } from 'node:vm'

const root = fileURLToPath(new URL('../', import.meta.url))
const [mode = 'preview', output = 'dist/site', feed] = process.argv.slice(2).filter(a => a !== '--next')
const switched = !existsSync(join(root, 'README.next.md'))
const next = switched || process.argv.includes('--next')
const trial = next && !switched // not publishable: no feed, and the version may be ahead of version.env
assert(['release', 'preview'].includes(mode), 'Use preview or release')
const source = path => read(join(root, 'site', path))
const projectText = path => read(join(root, path), 'utf8')
const release = projectText('packaging/macos/version.env')
const build = release.match(/^HILLTOP_BUILD=(\d+)$/m)[1]
const readme = projectText(trial ? 'README.next.md' : 'README.md')
const packaged = release.match(/^HILLTOP_VERSION=(\d+\.\d+\.\d+)$/m)[1]
const version = trial ? readme.match(/^## What’s new in (\d+\.\d+\.\d+)$/m)[1] : packaged
const releases = 'https://github.com/marcus/hilltop/releases'
const tag = `${releases}/tag/v${version}`
const base = `${releases}/download/v${version}`
const download = `${base}/Hilltop-${version}-macos-arm64.zip`
const linux = `${base}/hilltop-${version}-linux-amd64`

// The two summaries are written for each release. Substituting a template
// version here would let last release’s advice pass without a fresh look.
// Public instructions describe the hosted link flow. Sender setup is separate.
function checkInvitations(text, page) {
  assert.doesNotMatch(text, /\.hill+top(?![\w-]|\.\w)|\binvit(?:ation|e) files?\b/i,
    'Use private invitation links in ' + page)
}
checkInvitations(readme, 'README.md')
for (const name of readdirSync(join(root, 'docs/guides/active'))) {
  if (name.endsWith('.md')) checkInvitations(projectText('docs/guides/active/' + name), name)
}
assert(readme.includes(`## What’s new in ${version}\n`) && readme.includes(`(${tag})`),
  'Review README.md and update the release summary and notes link for ' + version)
if (!next) {
  const linuxGuide = projectText('docs/guides/active/linux.md')
  assert(linuxGuide.includes(`(${tag})`) && linuxGuide.includes(`base=${base}\n`) &&
    linuxGuide.includes(`name=hilltop-${version}-linux-amd64\n`), 'Update the Linux guide download instructions for ' + version)
}
if (!trial) {
  const distribution = projectText('docs/guides/active/distribution.md')
  assert(distribution.includes(`Hilltop ${version} (build ${build})`) && distribution.includes(download),
    'Update the distribution guide for ' + version + ' build ' + build)
}
for (const [, path] of readme.matchAll(/\]\((docs\/[^)#]+)(?:#[^)]*)?\)/g)) projectText(path)

const assets = new Map()
function add(name, bytes, file = name) {
  const hash = createHash('sha256').update(bytes).digest('hex').slice(0, 12)
  assets.set(name, { bytes, file, path: file + '?v=' + hash })
}
const shared = ['icon.svg', 'icon-180.png', 'icon-192.png', 'icon-512.png', 'favicon.ico', 'valley.webp']
const own = next ? ['site.css', 'home.js', 'join.js', 'preview.png', 'join-light.webp', 'join-dark.webp'].map(n => 'next/' + n)
  : ['site.js', 'site.css', 'preview.png']
// The new edition's files live in site/next and are published at the top, like the rest.
for (const name of [...shared, ...own]) add(name, source(name), name.replace('next/', ''))
assert(!/border-(left|inline-start)\s*:/.test(String(source(next ? 'next/site.css' : 'site.css'))), 'Use spacing instead of accent stripes')
const render = (text, prefix = '') => String(text).replace(
  /<!-- (release|preview) -->([\s\S]*?)<!-- \/\1 -->/g,
  (_, section, body) => section === mode ? body : ''
).replace(/\{\{([^}]+)\}\}/g, (_, key) => {
  if (/^icon:[a-z-]+$/.test(key)) {
    return String(source('icons/' + key.slice(5) + '.svg')).replace('<svg ', '<svg aria-hidden="true" ')
  }
  if (next && key === 'head') return render(source('next/head.html'), prefix).trimEnd()
  if (key.startsWith('face:')) return String(source('next/icons/' + key.slice(5) + '.svg')).trim().replace('<svg ', '<svg aria-hidden="true" ')
  if (key.startsWith('guide:')) {
    const path = 'docs/guides/active/' + key.slice(6) + '.md'
    projectText(path)
    return 'https://github.com/marcus/hilltop/blob/main/' + path
  }
  if (key === 'notes') return tag
  if (['conversation', 'trust', 'steps'].includes(key)) return render(source(key + '.html'), prefix)
  if (key === 'version') return version
  if (key === 'download') return download
  if (key === 'linux') return linux
  assert(assets.has(key), 'Unknown asset ' + key)
  return (key.endsWith('preview.png') ? '' : prefix) + assets.get(key).path
})
add('manifest.json', render(source('manifest.json')))
JSON.parse(assets.get('manifest.json').bytes)
if (next) buildNext()
else {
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
}
if (mode === 'release' && !trial) {
  assert(feed, 'Provide the verified appcast.xml from mac-appcast.sh')
  const xml = read(feed)
  assert(String(xml).includes('url="' + download + '"') && String(xml).includes('sparkle:edSignature='), 'Wrong enclosure')
  add('appcast.xml', xml)
}
const dir = join(output, '..')
mkdirSync(dir, {recursive:true})
const staged = mkdtempSync(join(dir, '.site-'))
try {
  for (const { file, bytes } of assets.values()) {
    mkdirSync(dirname(join(staged, file)), {recursive:true})
    write(join(staged, file), bytes)
  }
  renameSync(staged, output)
} finally {
  rmSync(staged, {force:true, recursive:true})
}
console.log(JSON.stringify({mode, edition:next ? 'next' : 'current', publishable:mode === 'release' && !trial, version, output, files:assets.size, download:mode === 'release' ? download : null}))

function buildNext() {
  const released = mode === 'release'
  // The principles are the same words in both READMEs. Only the last line differs, about 0.7.0.
  if (trial) {
    const principles = text => text.split('## What belongs in Hilltop\n')[1].split('\nThe [plan for the next version]')[0]
    assert.equal(principles(readme).split('\n## ')[0].trim(), principles(projectText('README.md')).trim(), 'Keep the principles the same in both READMEs')
  }
  for (const [name, output, prefix] of [['index.html', 'index.html', ''], ['join.html', 'join/index.html', '../'], ['invite.html', 'invite/index.html', '../'], ['agents.txt', 'agents.txt', '']]) {
    const text = render(source('next/' + name), prefix).replace(/\n{4,}/g, '\n\n\n')
    checkInvitations(text, name)
    assert(!text.includes('{{') && !/<!-- \/?(release|preview) -->/.test(text), 'Unfinished template in ' + name)
    assert(!text.includes('\u2014'), 'No em dashes in ' + name)
    assert.equal(text.includes(download), released && ['index.html', 'join.html'].includes(name))
    assert.equal(text.includes(linux + '.sha256'), released && name === 'agents.txt')
    if (!released) assert(!text.includes('github.com/'))
    if (name.endsWith('.html')) {
      for (const [, id] of text.matchAll(/(?:href="#|data-copy=")([^"]+)"/g)) assert(text.includes('id="' + id + '"'), id)
      // Nothing loads from anywhere else, and inline code or styles would be refused by the policy.
      assert(text.includes("content=\"default-src 'none'; script-src 'self';") && !text.includes('connect-src'), 'Keep the content security policy in ' + name)
      for (const [tag] of text.matchAll(/<(?:script|img|source|link rel="(?:icon|stylesheet|manifest|apple-touch-icon)")[^>]*>/g)) assert(!/(?:src|srcset|href)="(?:https?:)?\/\//.test(tag), 'Outside file: ' + tag)
      assert(!/<script(?![^>]*\bsrc=)|<style|\sstyle=|\son[a-z]+=/.test(text), 'Inline code or styles in ' + name)
    }
    add(output, text)
  }
  assert(String(assets.get('index.html').bytes).includes(`What’s new in ${version}?`))
  checkJoin(String(source('next/join.js')), String(assets.get('join/index.html').bytes))
}

// The join page holds a link that lets someone into a chat.
function checkJoin(script, html) {
  assert(!/fetch|XMLHttpRequest|sendBeacon|WebSocket|EventSource|import\(|Storage|cookie|indexedDB|console|innerHTML/.test(script), 'join.js must not send or store anything')
  assert.equal(html.match(/<script/g).length, 1)
  const place = runInNewContext(script.slice(script.indexOf('function place'), script.indexOf('// Built again')) + ';place')
  const link = '#' + 'aB3_-'.repeat(8) + 'xyz', mac = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)'
  for (const [hash, agent, touch, want] of [
    [link, mac, 0, 'mac'],
    [link, mac, 5, 'elsewhere'], // an iPad
    [link, 'Mozilla/5.0 (iPhone; CPU iPhone OS 27_0 like Mac OS X)', 5, 'elsewhere'],
    [link, 'Mozilla/5.0 (Linux; Android 17; Pixel 11)', 5, 'elsewhere'],
    [link, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)', 0, 'elsewhere'],
    [link, 'Mozilla/5.0 (X11; Linux x86_64)', 0, 'linux'],
    ['', mac, 0, 'broken'], [link.slice(0, 30), mac, 0, 'broken'], [link + '&x=1', mac, 0, 'broken']
  ]) {
    assert.equal(place(hash, agent, touch), want, agent + ' ' + hash)
    assert(html.includes('data-for="' + want + '"'))
  }
}
