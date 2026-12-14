const change = document.querySelector('#change')
change.hidden = false
let share = true
change.addEventListener('click', () => {
  share = !share
  document.querySelector('#answer').textContent = share
    ? 'Keep Share. Put Export in the menu.' : 'Keep Export. We print these albums.'
  document.querySelector('#response').textContent = share
    ? 'I’ll try that with a long album title.' : 'I’ll put Share in the menu instead.'
  change.textContent = share ? 'Try a different reply' : 'Show original reply'
})

for (const button of document.querySelectorAll('[data-copy]')) {
  const label = button.querySelector('span')
  const original = label.textContent
  label.setAttribute('aria-live', 'polite')
  let reset
  button.addEventListener('click', async () => {
    const source = document.getElementById(button.dataset.copy)
    try {
      await navigator.clipboard.writeText(source.textContent)
      label.textContent = 'Copied'
    } catch {
      const range = document.createRange()
      range.selectNodeContents(source)
      const selection = window.getSelection()
      selection.removeAllRanges()
      selection.addRange(range)
      label.textContent = 'Selected for copying'
    }
    clearTimeout(reset)
    reset = setTimeout(() => { label.textContent = original }, 2500)
  })
}
