// The part of the link after # lets whoever has it into the chat. This page sends it nowhere and
// stores it nowhere. It reaches Hilltop or the clipboard only when someone presses a button.

// What to show. The last part of every link is 32 random bytes, which is 43 characters.
function place(hash, agent, touch) {
  if (!/^#[A-Za-z0-9_-]{43}$/.test(hash)) return 'broken'
  if (/iPhone|iPad|iPod/.test(agent)) return 'iphone'
  if (/Android/.test(agent)) return 'android'
  if (/Mobile/.test(agent)) return 'elsewhere'
  // An iPad calls itself a Mac, but no Mac has a touchscreen.
  if (/Macintosh/.test(agent)) return touch > 1 ? 'iphone' : 'mac'
  return /Windows NT/.test(agent) ? 'windows' : /Linux|X11/.test(agent) ? 'linux' : 'elsewhere'
}

// Built again from its parts, so anything a message app added before the # is left behind.
const invitation = () => location.origin + '/join' + location.hash

const title = document.title
function show() {
  let found = place(location.hash, navigator.userAgent, navigator.maxTouchPoints)
  if (!document.querySelector(`[data-for="${found}"]`)) found = 'elsewhere'
  for (const part of document.querySelectorAll('[data-for]')) part.hidden = part.dataset.for !== found
  document.title = found === 'broken' ? 'This link isn’t complete · Hilltop' : title
}
show()
addEventListener('hashchange', show)

for (const kind of ['', '-iphone', '-android', '-linux', '-windows']) {
  document.getElementById('open' + kind)?.addEventListener('click', () => {
    // A browser doesn't say whether the app opened, so the other way in is always offered.
    document.getElementById('trouble' + kind).hidden = false
    location.href = 'hilltop:' + invitation()
  })
}
document.getElementById('download')?.addEventListener('click', () => {
  document.getElementById('after-download').textContent =
    'Downloading. Open the download, drag Hilltop to Applications and open it. Keep this page open and come back for step 2.'
})
document.getElementById('download-android')?.addEventListener('click', () => {
  document.getElementById('after-download-android').textContent =
    'Downloading. Open the download, allow your browser to install apps if Android asks, then tap Install. Keep this page open and come back for step 2.'
})

for (const button of document.querySelectorAll('[data-copy-link], [data-copy]')) {
  const label = button.querySelector('span'), before = label.textContent
  label.setAttribute('aria-live', 'polite')
  button.addEventListener('click', async () => {
    try {
      const text = button.dataset.copy ? document.getElementById(button.dataset.copy).textContent : invitation()
      await navigator.clipboard.writeText(text)
      label.textContent = 'Copied'
    } catch { label.textContent = button.dataset.copy ? 'Select it to copy it' : 'Copy it from the address bar' }
    setTimeout(() => { label.textContent = before }, 4000)
  })
}
