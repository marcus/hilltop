import { fill } from './box'
import { plainOf } from './copied'
import { copy } from './hilltop'
import { nameOf } from './links'

// What is copied from the conversation. Words where only words fit, and formatted everywhere else. As in Clipboard.swift.

/** The program around the screens can only copy words, so the page does it. If it may not, the words go that way. */
async function put(plain: string, give: (board: DataTransfer) => void) {
  let done = false
  const allow = (e: Event) => e.preventDefault(), take = (e: ClipboardEvent) => { e.preventDefault(); e.stopImmediatePropagation(); if (e.clipboardData) { give(e.clipboardData); done = true } }
  // Nothing is selected, and saying it can be copied anyway is what beforecopy is for.
  document.addEventListener('beforecopy', allow, true); document.addEventListener('copy', take, true)
  try { document.execCommand('copy') } finally { document.removeEventListener('beforecopy', allow, true); document.removeEventListener('copy', take, true) }
  if (!done) await copy(plain)
}
export const copyMessage = (markdown: string) => put(plainOf(markdown), board => fill(board, markdown))

/** A link that reads as a name here is copied as its address. */
function spelledOut(range: Range): { plain: string; html: string } | undefined {
  const of = range.commonAncestorContainer, root = of instanceof Element ? of : of.parentElement!
  const named = [...(root.closest('a') ? [] : root.querySelectorAll<HTMLAnchorElement>('a[href]'))].filter(a => a.firstChild && range.comparePoint(a.firstChild, 0) === 0 && range.comparePoint(a.firstChild, a.textContent!.length) === 0 && nameOf(a.getAttribute('href')!) === a.textContent)
  const names = named.map(a => a.firstChild!.nodeValue!)
  for (const a of named) a.firstChild!.nodeValue = a.getAttribute('href')!
  const out = document.createElement('div')
  out.append(range.cloneContents())
  const plain = getSelection()!.toString()
  for (const [i, a] of named.entries()) a.firstChild!.nodeValue = names[i]!
  return { plain, html: '<meta charset="utf-8">' + out.innerHTML }
}
const picked = () => { const s = getSelection(); return s?.rangeCount && !s.isCollapsed ? s.getRangeAt(0) : undefined }

/** What is selected in a message now, to be copied later, when something else may have the keyboard. */
export function selectedIn(row: Element): (() => Promise<void>) | undefined {
  const range = picked()
  if (!range?.intersectsNode(row)) return
  const { plain, html } = spelledOut(range)!
  return plain.trim() ? () => put(plain, board => { board.setData('text/plain', plain); board.setData('text/html', html) }) : undefined
}
/** WebKit selects the word under a right-click, and Copy would then take only that. So what was selected before stays, and nothing else. */
let before: Range | undefined, right = false
export function pressed(e: MouseEvent) { right = e.button === 2; before = picked()?.cloneRange() }
export function keepSelected() {
  if (!right) return
  const s = getSelection()
  right = false; s?.removeAllRanges()
  if (before) s?.addRange(before)
}
/** Ctrl C in the conversation. */
export function copied(e: ClipboardEvent) {
  const range = picked()
  if (!range || !e.clipboardData) return
  const { plain, html } = spelledOut(range)!
  e.preventDefault(); e.clipboardData.setData('text/plain', plain); e.clipboardData.setData('text/html', html)
}
