// Only Hilltop validates and spends invitations. The website handles an opaque
// fragment in memory and only copies it after a deliberate click.
const copyInvitation = document.getElementById('copy-invite')
if (copyInvitation) {
  const note = document.getElementById('invite-note')
  const status = document.getElementById('invite-status')
  const open = document.getElementById('open-app')
  const originalNote = note.textContent
  const originalStatus = status.textContent
  let link
  function readFragment() {
    const hash = location.hash
    if (hash === '#connect' || (!hash && link)) return
    link = null
    copyInvitation.classList.add('cta')
    copyInvitation.hidden = true
    open?.classList.add('cta')
    note.textContent = originalNote
    status.textContent = originalStatus
    if (!hash) return
    // Preserve an invitation through the page's own How it works navigation.
    history.replaceState(null, '', location.pathname)
    if (!/^#v2\.[A-Za-z0-9_-]{1,10923}$/.test(hash)) {
      status.textContent = 'This link looks incomplete. Ask the sender to copy it again.'
      return
    }
    link = 'https://hilltop.opentangle.com/invite/' + hash
    note.textContent = 'Copy your link, open Hilltop and choose Paste Invitation Link to review the names and deadline.'
    status.textContent = 'Keep this single-use link private. Opening this page doesn’t use it.'
    copyInvitation.hidden = false
    open?.classList.remove('cta')
  }
  readFragment()
  window.addEventListener('hashchange', readFragment)
  copyInvitation.addEventListener('click', async () => {
    if (!link) return
    const current = link
    try {
      await navigator.clipboard.writeText(current)
      if (link !== current) return
      status.textContent = 'Link copied. Choose Paste Invitation Link in Hilltop.'
      if (open) {
        open.classList.add('cta')
        copyInvitation.classList.remove('cta')
      }
    } catch {
      if (link === current) status.textContent = 'Copy the full link from the original message and paste it in Hilltop.'
    }
  })
}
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
