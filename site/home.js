for (const button of document.querySelectorAll('[data-copy]')) {
  const label = button.querySelector('span'), before = label.textContent
  label.setAttribute('aria-live', 'polite')
  button.addEventListener('click', async () => {
    const source = document.getElementById(button.dataset.copy)
    try {
      await navigator.clipboard.writeText(source.textContent)
      label.textContent = 'Copied'
    } catch {
      getSelection().selectAllChildren(source)
      label.textContent = 'Selected for copying'
    }
    setTimeout(() => { label.textContent = before }, 2500)
  })
}
// Put the app for this device first.
const agent = navigator.userAgent
const here = /iPhone|iPod/.test(agent) ? 'iphone' : /Linux|X11/.test(agent) && !/Android/.test(agent) ? 'linux' : 'mac'
const mine = document.querySelector(`[data-cta="${here}"]`)
if (mine) {
  for (const cta of document.querySelectorAll('[data-cta]')) cta.classList.add('alt')
  mine.classList.remove('alt')
  mine.parentElement.prepend(mine)
  mine.hidden = false
}
// A link to a question opens it.
const open = () => { const d = location.hash && document.getElementById(location.hash.slice(1)); if (d?.tagName === 'DETAILS') d.open = true }
open()
addEventListener('hashchange', open)
