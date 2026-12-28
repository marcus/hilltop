import { fromHTML, htmlOf, kind, plainOf } from './copied.ts'
import { bold, code, italic, strike, textOf, type Line } from './rich.ts'
import type { Format, Place } from './typing.ts'
import { Written } from './written.ts'

/** The last thing copied in Hilltop, for a paste that only brings its words. */
let copied = { plain: '', markdown: '' }

/** Puts a message on the clipboard, with its formatting for whoever has a use for it. */
export function fill(board: DataTransfer, markdown: string) {
  copied = { plain: plainOf(markdown), markdown }
  board.setData('text/plain', copied.plain); board.setData('text/html', htmlOf(markdown)); board.setData(kind, markdown)
}

/**
 * The page's side of a message box. The browser says what someone wants to do, `Written` says what comes of it, and this shows
 * that. Only an input method changes the page by itself, because nothing may move while it is choosing characters. When it's
 * done, the page is read once.
 */
export class Box {
  w = new Written()
  /** An input method is still deciding what the letters are. */
  composing = false
  /** On a phone an input method writes nearly every word, and takes it back to correct it. So this says what there is so far, without waiting for the end of the word. */
  #follows: boolean
  #soon?: Written
  /** The page has something in it that `w` doesn't know yet. */
  #ahead = false
  #keys: string[] = []
  #lines: HTMLElement[] = []
  #el: HTMLElement
  #told: (changed: boolean) => void

  /** `told` hears of every change, and of the insertion point going elsewhere. */
  constructor(el: HTMLElement, told: (changed: boolean) => void, follows = false) { this.#el = el; this.#told = told; this.#follows = follows; this.#draw() }
  /** What is written, with the word that is still being chosen where that is followed. */
  get now(): Written { return this.#soon ?? this.w }
  /** The word is done, because something else is wanted. */
  finish() { if (!this.composing) return; this.composing = false; this.#ahead = true; this.settle() }
  /** Everything it listens for. Gives a way to stop. */
  listen(): () => void {
    const el = this.#el, stop = new AbortController(), on = { signal: stop.signal }
    el.addEventListener('beforeinput', e => this.#before(e), on)
    el.addEventListener('input', () => {
      this.#ahead = true
      if (!this.composing) { setTimeout(() => this.settle()); return }
      if (!this.#follows) return
      const at = this.#selection(), was = this.now.markdown
      this.#soon = this.w.soon(this.#read(), at?.[0] ?? this.w.from, at?.[1] ?? this.w.to)
      this.#reveal(); this.#told(was !== this.#soon.markdown)
    }, on)
    el.addEventListener('compositionstart', () => { this.settle(); this.look(); this.composing = true; this.#told(false) }, on)
    // The letters may only come after this.
    el.addEventListener('compositionend', () => { this.composing = false; this.#ahead = true; setTimeout(() => this.settle()) }, on)
    el.addEventListener('copy', e => this.#copy(e), on)
    el.addEventListener('cut', e => { this.#copy(e); if (this.w.from !== this.w.to) this.do(w => w.insert('')) }, on)
    // Words dragged within the box would come twice.
    el.addEventListener('dragstart', e => e.preventDefault(), on)
    document.addEventListener('selectionchange', () => { if (this.#isHere && !this.composing && !this.#ahead) this.look() }, on)
    // WebKit writes where the insertion point is, even when a button has the keyboard. So it doesn't stay behind, and is back when you are.
    // When the whole window is left, the box still has the keyboard.
    el.addEventListener('blur', () => { if (!this.#isHere && this.#selection()) getSelection()!.removeAllRanges() }, on)
    el.addEventListener('focus', () => { if (!this.composing) this.#select() }, on)
    return () => stop.abort()
  }
  get #isHere() { return document.activeElement === this.#el }

  /** Shows something else. */
  show(markdown: string, line?: number) { this.#ahead = false; this.#soon = undefined; if (this.#follows) this.composing = false; this.w.show(markdown, line); this.#keys = []; this.#draw(); this.#told(false) }
  focus() { this.#el.focus({ preventScroll: true }); this.#select(); this.#reveal() }
  /** Changes what is written, and shows it. */
  do(change: (w: Written) => void) {
    if (this.#follows) this.finish()
    if (this.composing) return
    this.settle()
    if (this.#isHere) this.look()
    const was = this.w.lines
    change(this.w)
    this.#draw(); this.#reveal(); this.#told(was !== this.w.lines)
  }
  /** Takes in what an input method did. */
  settle() {
    if (!this.#ahead || this.composing) return
    this.#ahead = false; this.#soon = undefined
    const at = this.#selection(), was = this.w.lines
    this.w.took(this.#read(), at?.[0] ?? this.w.from, at?.[1] ?? this.w.to)
    this.#keys = []; this.#draw(); this.#reveal(); this.#told(was !== this.w.lines)
  }
  /** Learns where the insertion point is. */
  look() {
    const at = this.#selection()
    if (!at || at[0] === this.w.from && at[1] === this.w.to) return
    this.w.moved(...at); this.#told(false)
  }

  // MARK: What someone wants

  #before(e: InputEvent) {
    const t = e.inputType
    if (this.composing || e.isComposing || t.includes('omposition')) return
    e.preventDefault()
    // The keys have done it. WebKitGTK asks as well, for what an input method wrote.
    if (t.startsWith('history')) return
    this.do(w => {
      if (t === 'insertText' || t === 'insertReplacementText' || t === 'insertTranspose') {
        const [from, to] = t === 'insertText' ? [w.from, w.to] : this.#target(e) ?? [w.from, w.to]
        w.change(from, to, e.data ?? e.dataTransfer?.getData('text/plain') ?? '')
      } else if (t === 'insertFromDrop') {
        const r = e.getTargetRanges()[0], words = e.dataTransfer?.getData('text/plain')
        if (r && words) { const at = this.#at(r.startContainer, r.startOffset); w.moved(at, at); w.paste(words) }
      } else if (t === 'insertParagraph' || t === 'insertLineBreak') w.newLine()
      else if (t.startsWith('delete') && t !== 'deleteByCut' && t !== 'deleteByDrag') {
        // The keys of a phone don't say which one it was.
        if (t === 'deleteContentBackward' && w.unformats()) return
        const gone = w.from !== w.to ? [w.from, w.to] as const : this.#target(e)
        if (gone) w.change(...gone, '')
      }
    })
  }
  #target(e: InputEvent): [number, number] | undefined {
    const r = e.getTargetRanges()[0]
    if (!r || r.startContainer === r.endContainer && r.startOffset === r.endOffset) return
    return [this.#at(r.startContainer, r.startOffset), this.#at(r.endContainer, r.endOffset)]
  }
  /** The keys that write, once whoever is above has had theirs. True when it was one of them. */
  key(e: KeyboardEvent): boolean {
    this.settle()
    const k = e.key.toLowerCase(), ctrl = e.ctrlKey && !e.metaKey, one = formatFor(e)
    if (one && one !== 'link') this.do(w => w.apply(one))
    else if (ctrl && !e.altKey && k === 'a' && !e.shiftKey) this.do(w => w.selectAll())
    else if (ctrl && !e.altKey && (k === 'y' && !e.shiftKey || k === 'z' && e.shiftKey)) this.do(w => w.redo())
    else if (ctrl && !e.altKey && k === 'z') this.do(w => w.undo())
    else if (ctrl && !e.altKey && k === 'u' && !e.shiftKey) return true
    else if (e.key === 'Enter' && !ctrl) this.do(w => w.newLine())
    // With no letters there, the browser wouldn't say that someone wants to delete, and WebKit would go on into the conversation.
    else if (e.key === 'Backspace') { let took = false; this.do(w => { took = w.unformats() || !w.to }); return took }
    else if (e.key === 'Tab' && !ctrl && !e.altKey) { let took = false; this.do(w => { took = w.indent(e.shiftKey ? -1 : 1) }); return took }
    else if ((e.key === 'ArrowUp' || e.key === 'ArrowDown') && !ctrl && !e.altKey && !e.shiftKey) { let took = false; const { isInCode } = this.w; if (isInCode) this.do(w => { took = w.leaveCode(e.key === 'ArrowDown') }); return took }
    else return false
    return true
  }

  // MARK: The clipboard

  #copy(e: ClipboardEvent) {
    this.settle(); this.look()
    e.preventDefault()
    // A line break on its own leaves the clipboard as it was.
    const words = this.w.from === this.w.to ? '' : this.w.selectedMarkdown
    if (words && e.clipboardData) fill(e.clipboardData, words)
  }
  paste(board: DataTransfer) {
    const words = board.getData('text/plain')
    if (words) this.pasteWords(words, board.getData(kind) || undefined, board.getData('text/html'))
  }
  pasteWords(words: string, kept = words === copied.plain ? copied.markdown : undefined, html = '') { this.do(w => w.paste(words, kept, kept || w.isInCode ? undefined : fromHTML(html))) }

  // MARK: The page

  #draw() {
    const { lines } = this.w, el = this.#el, same = (i: number, by: number) => lines[i]?.block.kind === lines[i + by]?.block.kind
    const wide = marksOf(lines), keys = lines.map((l, i) => JSON.stringify([l, wide[i], same(i, -1), same(i, 1)]))
    let head = 0, foot = 0
    const most = Math.min(keys.length, this.#keys.length)
    while (head < most && keys[head] === this.#keys[head]) head++
    while (foot < most - head && keys[keys.length - 1 - foot] === this.#keys[this.#keys.length - 1 - foot]) foot++
    if (head < keys.length || keys.length !== this.#keys.length) {
      const made = lines.slice(head, lines.length - foot).map((l, i) => element(l, wide[head + i]!, !same(head + i, -1), !same(head + i, 1)))
      this.#lines = [...this.#lines.slice(0, head), ...made, ...foot ? this.#lines.slice(-foot) : []]
      if (this.#keys.length) {
        // The new ones come first. A box that is shorter for an instant would move the conversation.
        const after = el.children[this.#keys.length - foot] ?? null, gone = [...el.children].slice(head, this.#keys.length - foot)
        for (const m of made) el.insertBefore(m, after)
        for (const g of gone) g.remove()
      } else el.replaceChildren(...this.#lines)
      this.#keys = keys
    }
    if (this.#isHere) this.#select()
  }
  /** Puts the insertion point where it belongs, unless it's there. It's always in a line, or an input method would write beside it. */
  #select() {
    const { w } = this, now = this.#selection(), s = getSelection()
    if (now && now[0] === w.from && now[1] === w.to && s!.anchorNode !== this.#el && s!.focusNode !== this.#el) return
    const a = this.#spot(w.place(w.from)), b = w.from === w.to ? a : this.#spot(w.place(w.to))
    getSelection()?.setBaseAndExtent(a[0], a[1], b[0], b[1])
  }
  #spot(p: Place): [Node, number] {
    const line = this.#lines[p.line]!, walk = document.createTreeWalker(line, NodeFilter.SHOW_TEXT)
    let left = p.offset
    for (let n = walk.nextNode(); n; n = walk.nextNode()) { const size = n.nodeValue!.length; if (left <= size) return [n, left]; left -= size }
    return [line, 0]
  }
  #selection(): [number, number] | undefined {
    const s = getSelection()
    if (!s?.rangeCount) return
    const r = s.getRangeAt(0)
    return this.#el.contains(r.startContainer) && this.#el.contains(r.endContainer) ? [this.#at(r.startContainer, r.startOffset), this.#at(r.endContainer, r.endOffset)] : undefined
  }
  /** The lines of the page. An input method can leave one that has lost its element, as loose words. */
  #rows(): Node[][] {
    const rows: Node[][] = []
    let loose: Node[] | undefined
    for (const n of this.#el.childNodes) if (n instanceof HTMLDivElement) { loose = undefined; rows.push([n]) } else if (loose) loose.push(n); else rows.push(loose = [n])
    return rows
  }
  /** The place of something in the page, counted in letters. */
  #at(node: Node, offset: number): number {
    let before = 0
    const stop = node === this.#el ? node.childNodes[offset] : node
    for (const [i, row] of this.#rows().entries()) {
      if (i) before++
      for (const n of row) {
        if (n === stop && node === this.#el) return before
        if (n.contains(node)) { const r = document.createRange(); r.setStart(n, 0); r.setEnd(node, offset); return before + r.toString().length }
        before += n.textContent!.length
      }
    }
    return before
  }
  /** The words in the page, however an input method left them. */
  #read(): string { return this.#rows().map(row => row.map(n => n.textContent).join('')).join('\n') }
  /** Keeps the insertion point in view in a box that scrolls. */
  #reveal() {
    const el = this.#el, s = getSelection()
    if (!this.#isHere || el.scrollHeight <= el.clientHeight || !s?.rangeCount) return
    const line = this.#lines[this.w.place(this.w.to).line] ?? el, r = s.getRangeAt(0).cloneRange()
    r.collapse(false)
    const at = r.getClientRects()[0] ?? line.getBoundingClientRect(), box = el.getBoundingClientRect(), room = 10
    if (at.bottom > box.bottom - room) el.scrollTop += at.bottom - box.bottom + room
    else if (at.top < box.top + room) el.scrollTop -= box.top + room - at.top
  }
  /** Where the words between two places are, for what points at them. */
  rect(from: number, to: number): DOMRect { const r = this.range(from, to); return [...r.getClientRects()].at(0) ?? this.#lines[this.w.place(from).line]!.getBoundingClientRect() }
  range(from: number, to: number): Range { const r = document.createRange(); r.setStart(...this.#spot(this.w.place(from))); r.setEnd(...this.#spot(this.w.place(to))); return r }
}

/** The key for each, as in Format.swift, with Ctrl for ⌘ and Alt for ⌥. */
function formatFor(e: KeyboardEvent): Format | undefined {
  if (!e.ctrlKey || e.metaKey || e.getModifierState('AltGraph')) return
  const k = e.key.toLowerCase()
  if (e.altKey) return e.code === 'KeyC' && !e.shiftKey ? 'codeBlock' : undefined
  if (!e.shiftKey) return k === 'b' ? 'bold' : k === 'i' ? 'italic' : undefined
  return k === 'x' ? 'strikethrough' : k === 'c' ? 'code' : ({ Digit7: 'numbers', Digit8: 'bullets', Digit9: 'quote' } as const)[e.code as 'Digit7']
}

/** As wide as in the message, so nothing moves when it's sent. A list goes by its longest number. */
function marksOf(lines: Line[]): number[] {
  const mark = (l: Line) => l.block.kind === 'bullet' ? 1 : l.block.kind === 'number' ? String(l.block.n).length + 1 : 0, out: number[] = []
  for (let i = 0; i < lines.length;) {
    let end = i, most = 0
    while (end < lines.length && mark(lines[end]!)) most = Math.max(most, mark(lines[end++]!))
    if (end === i) end++
    while (out.length < end) out.push(most)
    i = end
  }
  return out
}
function element(l: Line, wide: number, first: boolean, last: boolean): HTMLElement {
  const el = document.createElement('div'), b = l.block
  el.className = `l ${b.kind}${first ? ' first' : ''}${last ? ' last' : ''}`
  if (b.kind === 'bullet' || b.kind === 'number') { el.dataset.mark = b.kind === 'bullet' ? '•' : b.n + '.'; el.style.setProperty('--deep', String(b.depth)); el.style.setProperty('--mark', wide * 0.68 + 'em') }
  for (const r of l.runs) {
    const name = [r.style & bold && 'b', r.style & italic && 'i', r.style & strike && 's', r.style & code && 'c', r.link && 'a'].filter(Boolean).join(' ')
    if (!name) { el.append(r.text); continue }
    const span = document.createElement(r.style & code ? 'code' : 'span')
    span.className = name; span.textContent = r.text; el.append(span)
  }
  if (!textOf(l)) el.append(document.createElement('br'))
  return el
}
