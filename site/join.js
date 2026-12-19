// The part of the link after # lets whoever has it into the chat. This page sends it nowhere and
// stores it nowhere. It reaches Hilltop or the clipboard only when someone presses a button.

// What to show. The last part of every link is 32 random bytes, which is 43 characters.
function place(hash, agent, touch) {
  if (!/^#[A-Za-z0-9_-]{43}$/.test(hash)) return 'broken'
  if (/iPhone|iPod/.test(agent)) return 'iphone'
  if (/iPad|Android|Mobile/.test(agent)) return 'elsewhere'
  // An iPad calls itself a Mac, but no Mac has a touchscreen.
  if (/Macintosh/.test(agent)) return touch > 1 ? 'elsewhere' : 'mac'
  return /Linux|X11/.test(agent) ? 'linux' : 'elsewhere'
}

// Built again from its parts, so anything a message app added before the # is left behind.
const invitation = () => location.origin + '/join' + location.hash

function show() {
  const found = place(location.hash, navigator.userAgent, navigator.maxTouchPoints)
  for (const part of document.querySelectorAll('[data-for]')) part.hidden = part.dataset.for !== found
  if (found === 'broken') document.title = 'This link isn’t complete · Hilltop'
}
show()
addEventListener('hashchange', show)

document.getElementById('open').addEventListener('click', () => {
  // A browser doesn't say whether the app opened, so the other way in is always offered.
  document.getElementById('trouble').hidden = false
  location.href = 'hilltop:' + invitation()
})
document.getElementById('open-iphone').addEventListener('click', () => {
  document.getElementById('trouble-iphone').hidden = false
  location.href = 'hilltop:' + invitation()
})
document.getElementById('download')?.addEventListener('click', () => {
  document.getElementById('after-download').textContent =
    'Downloading. Open the download, drag Hilltop to Applications and open it. Keep this page open and come back for step 2.'
})

const share = document.getElementById('share')
if (navigator.share) {
  share.hidden = false
  share.addEventListener('click', () => { navigator.share({ url: invitation() }).catch(() => {}) })
  document.querySelector('[data-for=elsewhere] [data-copy-link]').classList.remove('cta')
}

for (const button of document.querySelectorAll('[data-copy-link]')) {
  const label = button.querySelector('span'), before = label.textContent
  label.setAttribute('aria-live', 'polite')
  button.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(invitation())
      label.textContent = 'Copied'
    } catch { label.textContent = 'Copy it from the address bar' }
    setTimeout(() => { label.textContent = before }, 4000)
  })
}
