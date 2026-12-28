import { pasted } from './hilltop'
import { phone } from './phone'
import { store } from './store.svelte'

/** A field for words. The message box has a menu of its own. */
const isField = (el: EventTarget | null): el is HTMLInputElement | HTMLTextAreaElement => el instanceof HTMLTextAreaElement || el instanceof HTMLInputElement && /^(text|search|password)$/.test(el.type)

/**
 * A right-click where nothing here has a menu. The web view would show its own, with Reload and Inspect Element.
 * In a field for words you get what you would look for there, and anywhere else nothing.
 */
export function onlyOurMenu(e: MouseEvent) {
  if (e.defaultPrevented) return
  // A phone has a menu of its own for words, with the handles to select them.
  if (phone && (isField(e.target) || (e.target as HTMLElement).closest('[contenteditable], .picks'))) return
  e.preventDefault()
  const el = e.target
  if (!isField(el) || el.disabled || el.readOnly) return
  const from = el.selectionStart ?? 0, to = el.selectionEnd ?? 0, secret = el.type === 'password'
  const act = (what: string, words?: string) => { el.focus(); el.setSelectionRange(from, to); document.execCommand(what, false, words) }
  store.menu = { x: e.clientX, y: e.clientY, items: [
    { name: 'Cut', key: 'Ctrl X', off: from === to || secret, go: () => act('cut') }, { name: 'Copy', key: 'Ctrl C', off: from === to || secret, go: () => act('copy') },
    { name: 'Paste', key: 'Ctrl V', go: async () => { const words = await pasted(); if (words) act('insertText', words) } },
    { name: 'Select All', key: 'Ctrl A', line: true, off: !el.value, go: () => { el.focus(); el.select() } },
  ] }
}
