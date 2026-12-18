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
// A link to a question opens it.
const open = () => { const d = location.hash && document.getElementById(location.hash.slice(1)); if (d?.tagName === 'DETAILS') d.open = true }
open()
addEventListener('hashchange', open)
