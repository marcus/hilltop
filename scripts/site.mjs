// Build the website: a release, or a preview with no download links. No package install.
//
//   node scripts/site.mjs preview OUTPUT
//   node scripts/site.mjs release OUTPUT APPCAST
//
// See docs/guides/active/website.md.
import { readdirSync, readFileSync as read, writeFileSync as write, mkdirSync, renameSync, mkdtempSync, rmSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'
import assert from 'node:assert/strict'
import { runInNewContext } from 'node:vm'

const root = fileURLToPath(new URL('../', import.meta.url))
const [mode = 'preview', output = 'dist/site', feed] = process.argv.slice(2)
assert(['release', 'preview'].includes(mode), 'Use preview or release')
const released = mode === 'release'
const source = path => read(join(root, 'site', path))
const projectText = path => read(join(root, path), 'utf8')
const settings = projectText('packaging/macos/version.env')
const version = settings.match(/^HILLTOP_VERSION=(\d+\.\d+\.\d+)$/m)[1]
const build = settings.match(/^HILLTOP_BUILD=(\d+)$/m)[1]
const testflight = settings.match(/^HILLTOP_TESTFLIGHT_URL=(.*)$/m)?.[1] ?? ''
if (testflight && !/^https:\/\/testflight\.apple\.com\/join\/[A-Za-z0-9_-]+$/.test(testflight)) {
  console.error('HILLTOP_TESTFLIGHT_URL must be blank or a public https://testflight.apple.com/join/ link')
  process.exit(1)
}
// The apps for Linux, Windows and Android have releases of their own. The pages say nothing about one until it is out.
const linux = projectText('everywhere/linux/version.env').match(/^HILLTOP_LINUX_VERSION=(.*)$/m)[1]
if (!/^(\d+(\.\d+){2,3})?$/.test(linux)) {
  console.error('HILLTOP_LINUX_VERSION must be blank or a version')
  process.exit(1)
}
const windows = projectText('everywhere/windows/version.env').match(/^HILLTOP_WINDOWS_VERSION=(.*)$/m)[1]
if (!/^(\d+(\.\d+){2,3})?$/.test(windows)) {
  console.error('HILLTOP_WINDOWS_VERSION must be blank or a version')
  process.exit(1)
}
const android = projectText('everywhere/android/version.env').match(/^HILLTOP_ANDROID_VERSION=(.*)$/m)[1]
if (!/^(\d+(\.\d+){2,3})?$/.test(android)) {
  console.error('HILLTOP_ANDROID_VERSION must be blank or a version')
  process.exit(1)
}
const androidFingerprints = (process.env.HILLTOP_ANDROID_SHA256 ?? '').split(',').map(s => s.trim().toUpperCase()).filter(Boolean)
for (const fp of androidFingerprints) {
  if (!/^([0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(fp)) {
    console.error('HILLTOP_ANDROID_SHA256 must be colon-separated SHA-256 hex fingerprints')
    process.exit(1)
  }
}
const apk = `https://github.com/marcus/hilltop/releases/download/android-v${android}/Hilltop-${android}.apk`
const setup = `https://github.com/marcus/hilltop/releases/download/windows-v${windows}/Hilltop-Setup-${windows}.exe`
const deb = cpu => `https://github.com/marcus/hilltop/releases/download/linux-v${linux}/hilltop_${linux}_${cpu}.deb`
const tag = `https://github.com/marcus/hilltop/releases/tag/v${version}`
const files = `https://github.com/marcus/hilltop/releases/download/v${version}`
const download = `${files}/Hilltop-${version}-macos-arm64.zip`

// Summaries are written for each release, so last release's advice can't pass without a fresh look.
const readme = projectText('README.md')
assert(readme.includes(`## What’s new in ${version}\n`) && readme.includes(`(${tag})`), 'Review README.md and update the release summary and notes link for ' + version)
const news = projectText('CHANGES.md').split(/^## /m).find(part => part.startsWith(version + ' '))?.replace(/^.*\n/, '').trim()
const summary = readme.split(`## What’s new in ${version}\n`)[1].split('\n[Release notes]')[0].trim()
assert(news && summary === news, `README.md and CHANGES.md should say the same about ${version}`)
// Every link from the README and the guides to a file here leads somewhere.
const guides = readdirSync(join(root, 'docs/guides/active')).map(name => 'docs/guides/active/' + name)
for (const page of ['README.md', 'CONTRIBUTING.md', ...guides]) {
  for (const [, path] of projectText(page).matchAll(/\]\((?!https?:|#)([^)#]+)(?:#[^)]*)?\)/g)) projectText(join(dirname(page), path))
}

const assets = new Map()
function add(name, bytes, file = name) {
  const hash = createHash('sha256').update(bytes).digest('hex').slice(0, 12)
  assets.set(name, { bytes, file, path: file + '?v=' + hash })
}
// The code people point an iPhone at is a picture, so it has to be made again when the link changes.
const code = String(source('testflight.svg')).trim()
if (testflight && !code.includes(`data-opens="${testflight}"`)) {
  console.error('site/testflight.svg is a code for another link. Make it again for ' + testflight)
  process.exit(1)
}
const androidCode = String(source('android.svg')).trim()
assert(androidCode.includes('data-opens="https://hilltop.opentangle.com"'), 'site/android.svg is a code for another page')
const shared = ['icon.svg', 'icon-180.png', 'icon-192.png', 'icon-512.png', 'favicon.ico', 'valley.webp', 'valley-clear.webp', 'letter.webp', 'site.css', 'home.js', 'scene.js', 'chat.js', 'join.js', 'preview.png', 'join-light.webp', 'join-dark.webp']
for (const name of shared) add(name, source(name))
assert(!/border-(left|inline-start)\s*:/.test(String(source('site.css'))), 'Use spacing instead of accent stripes')
const forLinux = released && linux !== '', forWindows = released && windows !== '', forAndroid = released && android !== ''
const sections = new Set([mode, testflight ? 'testflight' : 'no-testflight', forLinux ? 'linux' : 'no-linux', forWindows ? 'windows' : 'no-windows', forAndroid ? 'android' : 'no-android'])
const render = (text, prefix = '') => {
  let out = String(text), prev
  do {
    prev = out
    out = out.replace(
      /<!-- (release|preview|testflight|no-testflight|linux|no-linux|windows|no-windows|android|no-android) -->([\s\S]*?)<!-- \/\1 -->/g,
      (_, section, body) => sections.has(section) ? body : ''
    )
  } while (out !== prev)
  return out.replace(/\{\{([^}]+)\}\}/g, (_, key) => {
  if (/^icon:[a-z-]+$/.test(key)) {
    return String(source('icons/' + key.slice(5) + '.svg')).replace('<svg ', '<svg aria-hidden="true" ')
  }
  if (key === 'head') return render(source('head.html'), prefix).trimEnd()
  if (key.startsWith('face:')) return String(source('icons/' + key.slice(5) + '.svg')).trim().replace('<svg ', '<svg aria-hidden="true" ')
  if (key.startsWith('guide:')) {
    const path = 'docs/guides/active/' + key.slice(6) + '.md'
    projectText(path)
    return 'https://github.com/marcus/hilltop/blob/main/' + path
  }
  if (key === 'notes') return tag
  if (key === 'news') return html(news)
  if (key === 'version') return version
  if (key === 'testflight') return testflight
  if (key === 'testflight-code') return code
  if (key === 'android-code') return androidCode
  if (key === 'linux') return linux
  if (key.startsWith('deb:')) return deb(key.slice(4))
  if (key === 'windows') return windows
  if (key === 'setup') return setup
  if (key === 'android') return android
  if (key === 'apk') return apk
  if (key === 'download') return download
  if (key === 'files') return files
  assert(assets.has(key), 'Unknown asset ' + key)
  return (key.endsWith('preview.png') ? '' : prefix) + assets.get(key).path
})
}
add('arch.sh', source('arch.sh'))
if (forWindows) add('windows.ps1', source('windows.ps1'))
if (released) add('cli.sh', render(source('cli.sh')))
add('manifest.json', render(source('manifest.json')))
JSON.parse(assets.get('manifest.json').bytes)
for (const [name, output, prefix] of [['index.html', 'index.html', ''], ['join.html', 'join/index.html', '../'], ['agents.txt', 'agents.txt', '']]) {
  const text = render(source(name), prefix).replace(/\n{4,}/g, '\n\n\n')
  assert(!text.includes('{{') && !/<!-- \/?(release|preview|(no-)?(testflight|linux|windows|android)) -->/.test(text), 'Unfinished template in ' + name)
  assert(!text.includes('\u2014'), 'No em dashes in ' + name)
  assert.equal(text.includes(download), released)
  assert.equal(text.includes(files + '/$file.sha256'), released && name === 'agents.txt')
  if (!released) assert(!text.includes('github.com/'))
  if (name.endsWith('.html')) assert.equal(text.includes(deb('amd64')) && text.includes(deb('arm64')) && text.includes('https://hilltop.opentangle.com/arch.sh | bash'), forLinux)
  assert.equal(/_amd64[.]deb|app for (<[^>]+>)?Linux/.test(text), forLinux, 'Linux in ' + name)
  if (name.endsWith('.html')) assert.equal(text.includes(setup), forWindows)
  assert.equal(text.includes('https://hilltop.opentangle.com/windows.ps1 | iex'), forWindows, 'Windows in ' + name)
  if (name.endsWith('.html')) assert.equal(text.includes(apk), forAndroid)
  if (name.endsWith('.html')) {
    assert.equal(text.includes('https://testflight.apple.com/'), Boolean(testflight))
    if (testflight) assert(text.includes(`href="${testflight}"`) && (name === 'index.html' || text.includes('Get Hilltop on TestFlight')))
    if (released && name === 'index.html') {
      assert(text.includes('Free and <a href="https://github.com/marcus/hilltop">open source</a>') && text.includes('https://hilltop.opentangle.com/cli.sh | bash'))
      if (testflight) assert(text.includes(`data-cta="iphone" href="${testflight}"`))
    }
    for (const [, id] of text.matchAll(/(?:href="#|data-copy=")([^"]+)"/g)) assert(text.includes('id="' + id + '"'), id)
    // Nothing loads from anywhere else, and inline code or styles would be refused by the policy.
    assert(text.includes("content=\"default-src 'none'; script-src 'self';") && !text.includes('connect-src'), 'Keep the content security policy in ' + name)
    for (const [tag] of text.matchAll(/<(?:script|img|source|link rel="(?:icon|stylesheet|manifest|apple-touch-icon)")[^>]*>/g)) assert(!/(?:src|srcset|href)="(?:https?:)?\/\//.test(tag), 'Outside file: ' + tag)
    assert(!/<script(?![^>]*\bsrc=)|<style|\sstyle=|\son[a-z]+=/.test(text), 'Inline code or styles in ' + name)
  }
  add(output, text)
}
assert(String(assets.get('index.html').bytes).includes(`What’s new in ${version}?`))
checkJoin(String(source('join.js')), String(assets.get('join/index.html').bytes))
if (released) {
  assert(feed, 'Provide the verified appcast.xml from mac-appcast.sh')
  const xml = read(feed)
  const text = String(xml)
  assert(text.includes(`<sparkle:shortVersionString>${version}</sparkle:shortVersionString>`) &&
    text.includes(`<sparkle:version>${build}</sparkle:version>`), 'Wrong appcast version or build')
  assert(text.includes(`url="${download}"`) && /sparkle:edSignature="[^"]+"/.test(text) && text.includes('<!-- sparkle-signatures:'), 'Expected a signed feed and enclosure')
  add('appcast.xml', xml)
  if (androidFingerprints.length) {
    const assetlinks = JSON.stringify([{
      relation: ['delegate_permission/common.handle_all_urls'],
      target: { namespace: 'android_app', package_name: 'com.opentangle.hilltop', sha256_cert_fingerprints: androidFingerprints }
    }], null, 2) + '\n'
    add('.well-known/assetlinks.json', assetlinks)
  }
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
console.log(JSON.stringify({mode, version, output, files:assets.size, download:released ? download : null}))

// The few kinds of Markdown CHANGES.md uses: paragraphs, lists, bold, code and links.
function html(text) {
  const inline = part => part.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
    .replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>').replace(/`(.+?)`/g, '<b class="typed">$1</b>')
    .replace(/\[(.+?)\]\((https:[^)\s]+)\)/g, released ? '<a href="$2">$1</a>' : '$1')
  return text.split(/\n{2,}/).map(block => /^- /.test(block)
    ? '<ul>' + block.split(/\n(?=- )/).map(item => '<li>' + inline(item.slice(2).replace(/\n\s*/g, ' ')) + '</li>').join('') + '</ul>'
    : '<p>' + inline(block.replace(/\n/g, ' ')) + '</p>').join('\n    ')
}

// The join page holds a link that lets someone into a chat.
function checkJoin(script, html) {
  assert(!/fetch|XMLHttpRequest|sendBeacon|navigator\.share|WebSocket|EventSource|import\(|Storage|cookie|indexedDB|console|innerHTML/.test(script), 'join.js must not send or store anything')
  assert.equal(html.match(/<script/g).length, 1)
  const phone = html.split('data-for="iphone"')[1].split('data-for=')[0]
  assert(phone.includes('id="open-iphone"') && phone.includes('data-copy-link'))
  assert.equal(phone.includes('<ol class="two">'), Boolean(testflight))
  assert.equal(phone.includes('Get Hilltop on TestFlight'), Boolean(testflight))
  assert.equal(phone.includes('in TestFlight'), !testflight)
  const desk = html.split('data-for="linux"')[1].split('data-for=')[0]
  assert.equal(desk.includes('id="open-linux"'), forLinux)
  assert.equal(desk.includes('hilltop join -'), !forLinux)
  assert(desk.includes('data-copy-link'))
  assert.equal(html.includes('id="open-windows"'), forWindows)
  assert.equal(html.includes('id="open-android"'), forAndroid)
  const place = runInNewContext(script.slice(script.indexOf('function place'), script.indexOf('// Built again')) + ';place')
  const link = '#' + 'aB3_-'.repeat(8) + 'xyz', mac = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)'
  for (const [hash, agent, touch, want] of [
    [link, mac, 0, 'mac'],
    [link, mac, 5, 'iphone'], // an iPad
    [link, 'Mozilla/5.0 (iPad; CPU OS 27_0 like Mac OS X) Mobile/15E148', 5, 'iphone'], // one asked for the mobile site
    [link, 'Mozilla/5.0 (iPhone; CPU iPhone OS 27_0 like Mac OS X)', 5, 'iphone'],
    [link, 'Mozilla/5.0 (Linux; Android 17; Pixel 11)', 5, 'android'],
    [link, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)', 0, 'windows'],
    [link, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)', 10, 'windows'], // one with a touchscreen
    [link, 'Mozilla/5.0 (X11; Linux x86_64)', 0, 'linux'],
    ['', mac, 0, 'broken'], [link.slice(0, 30), mac, 0, 'broken'], [link + '&x=1', mac, 0, 'broken']
  ]) {
    assert.equal(place(hash, agent, touch), want, agent + ' ' + hash)
    assert(html.includes('data-for="' + ((want === 'windows' && !forWindows) || (want === 'android' && !forAndroid) ? 'elsewhere' : want) + '"'))
  }
}
