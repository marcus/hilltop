import { addressIn, isAddress } from './links.ts'
import { alike, code, bold, isItem, italic, linesOf, markdownOf, merged, renumbered, run, same, sameBlock, split, strike, text, textOf, type Block, type Known, type Line, type Run } from './rich.ts'
import { indented, isKind, lineEnds, newLine, outdented, plain, put, shape, shaped, slice, toggled, type Format, type Place } from './typing.ts'

interface Moment { lines: Line[]; from: number; to: number; chosen?: number }
const blocks: Format[] = ['bullets', 'numbers', 'quote', 'codeBlock']

/**
 * What is being written, with its formatting. The same as Written.swift: the box says which letters went and which came, and this
 * says what they are. Positions count every letter, with one between two lines. A bullet has none, so nothing can land inside it.
 */
export class Written {
  lines: Line[] = [{ block: text, runs: [] }]
  from = 0
  to = 0
  /** What the next letter will be, when that isn't the same as the one before it. */
  chosen?: number
  /** Everything was asked for, and not only the words that are all there is. */
  #all = false
  #known: Known = new Map()
  #past: Moment[] = []
  #future: Moment[] = []
  /** What is being typed or deleted without a pause for anything else, which is one step. */
  #going?: { taking: boolean; end: number }

  get string() { return this.lines.map(textOf).join('\n') }
  get length() { return this.lines.reduce((n, l) => n + textOf(l).length + 1, -1) }
  /** As it's saved and sent. Nothing, when only a bullet or an empty block is there. */
  get markdown() {
    if (this.lines.some(l => l.runs.length)) return markdownOf(this.lines, this.#known)
    return this.lines.some(l => l.block.kind !== 'text') ? '' : '\n'.repeat(this.lines.length - 1)
  }
  place(at: number): Place {
    for (const [line, l] of this.lines.entries()) { const n = textOf(l).length; if (at <= n || line === this.lines.length - 1) return { line, offset: Math.min(at, n) }; at -= n + 1 }
    return { line: 0, offset: 0 }
  }
  at(p: Place) { return this.lines.slice(0, p.line).reduce((n, l) => n + textOf(l).length + 1, 0) + Math.min(p.offset, textOf(this.lines[p.line]!).length) }
  /** The first and last line of what is selected. */
  get ends(): [Place, Place] {
    const a = this.place(this.from), b = this.place(this.to)
    // Dragging down to the start of a line doesn't mean that line.
    return [a, b.line > a.line && !b.offset ? { line: b.line - 1, offset: textOf(this.lines[b.line - 1]!).length } : b]
  }
  get #line() { return this.lines[this.place(this.from).line]! }
  /** The insertion point is in a block of code. */
  get isInCode() { return this.#line.block.kind === 'code' }

  // MARK: What is on

  /** What the letters on either side make of the insertion point, or the first letter of what is selected. */
  #here(from: number, to: number): { style: number; link?: string } {
    const p = this.place(from), runs = this.lines[p.line]!.runs, n = textOf(this.lines[p.line]!).length
    const on = slice(runs, p.offset, p.offset + 1)[0], near = to > from ? on : p.offset ? slice(runs, p.offset - 1, p.offset)[0] : undefined
    // Inside a link, not at its end.
    return { style: near?.style ?? 0, link: p.offset < n && near?.link && on?.link === near.link ? near.link : undefined }
  }
  get next() { const h = this.#here(this.from, this.to); return { style: this.chosen ?? h.style, link: h.link } }
  get #style() {
    if (this.from === this.to) return this.next.style
    const a = this.place(this.from), b = this.place(this.to)
    let all = bold | italic | strike | code, any = false
    for (let i = a.line; i <= b.line; i++) for (const r of slice(this.lines[i]!.runs, i === a.line ? a.offset : 0, i === b.line ? b.offset : Infinity)) { any = true; all &= r.style }
    return any ? all : 0
  }
  /** The formatting at the insertion point, or shared by everything selected. */
  get formats(): Set<Format> {
    const [a, b] = this.ends, style = this.#style, out = new Set<Format>()
    if (style & bold) out.add('bold')
    if (style & italic) out.add('italic')
    if (style & strike) out.add('strikethrough')
    if (style & code) out.add('code')
    if (this.linkHere) out.add('link')
    for (const f of blocks) if (this.lines.slice(a.line, b.line + 1).every(l => isKind(l.block, f))) out.add(f)
    return out
  }
  /** An unfinished @name before the insertion point, and where it starts. */
  get mention(): { from: number; name: string } | undefined {
    const p = this.place(this.from), l = this.lines[p.line]!
    if (this.from !== this.to || l.block.kind === 'code') return
    const m = textOf(l).slice(Math.max(0, p.offset - 42), p.offset).match(/(^|[^\p{L}\p{N}])@([^@]{0,39})$/u)
    return m ? { from: this.from - m[2]!.length - 1, name: m[2]! } : undefined
  }

  // MARK: What someone did

  /** Shows something else. There is nothing to undo into. Writing goes on at the end, or at the end of this line. */
  show(markdown: string, line?: number) {
    this.lines = linesOf(markdown); this.#all = false
    this.from = this.to = line !== undefined && this.lines[line] ? this.at({ line, offset: Infinity }) : this.length
    this.chosen = undefined; this.#past = []; this.#future = []; this.#going = undefined
  }
  /** The insertion point is somewhere else. */
  moved(from: number, to: number) {
    if (from === this.from && to === this.to) return
    this.from = from; this.to = to; this.chosen = undefined; this.#going = undefined; this.#all = false
  }
  selectAll() { this.moved(0, this.length); this.#all = true }

  /** The words are these now, and the insertion point is there. For what an input method did by itself. */
  took(now: string, from: number, to: number) {
    const old = this.string
    if (old === now) { this.moved(from, to); return }
    const rest = old.length - this.to
    // What was selected is what went, also when the same letter came back.
    if (this.to > this.from && now.length - rest >= this.from && now.startsWith(old.slice(0, this.from)) && now.endsWith(old.slice(this.to))) { this.change(this.from, this.to, now.slice(this.from, now.length - rest), from, to); return }
    // Otherwise the insertion point tells where, when a letter was typed beside the same one.
    const most = Math.min(old.length, now.length), after = Math.min(most, Math.max(0, now.length - to))
    let head = 0, foot = 0
    const end = () => old[old.length - 1 - foot] === now[now.length - 1 - foot]
    while (foot < after && end()) foot++
    while (head < most - foot && old[head] === now[head]) head++
    while (head + foot < most && end()) foot++
    // Never through the middle of an emoji.
    if (head && /[\ud800-\udbff]/.test(now[head - 1]!)) head--
    if (foot && /[\udc00-\udfff]/.test(now[now.length - foot]!)) foot--
    this.change(head, old.length - foot, now.slice(head, now.length - foot), from, to)
  }

  /** What would be written if an input method stopped here. Nothing is taken in yet. */
  soon(now: string, from: number, to: number): Written {
    const it = new Written()
    it.lines = this.lines; it.from = this.from; it.to = this.to; it.chosen = this.chosen; it.#known = new Map(this.#known)
    it.took(now, from, to)
    return it
  }

  /** The letters between two positions went, and others came in their place. */
  change(gone: number, until: number, came: string, from = gone + came.length, to = from) {
    const here = gone === this.from && until === this.to, a = this.place(gone), next = this.next, isInCode = this.lines[a.line]!.block.kind === 'code'
    // Correcting the word before leaves a button that was just chosen as it is.
    const kept = this.from === this.to && !here && (came ? until <= this.from : until < this.from) ? this.chosen : undefined
    if (here && came === '\n' && newLine(this.lines, a)) { this.newLine(); return }
    const look = here ? next : this.#here(gone, until)
    // Code means what it says. The keyboard's own quotes and dashes don't work in it.
    if (isInCode || look.style & code) { const was = came; came = straight(came, this.string.slice(gone, until)); from += came.length - was.length; to += came.length - was.length }
    this.#step(!came, until, came)
    this.#replace(gone, until, came ? lineEnds(came).split('\n').map(s => s ? [run(s, look.style, look.link)] : []) : [[]])
    this.from = Math.min(Math.max(0, from), this.length); this.to = Math.min(Math.max(this.from, to), this.length)
    this.chosen = kept; this.#all = false
    this.#going!.end = this.from
    if (!here || came.length !== 1 || this.from !== this.to) return
    const p = this.place(this.from), made = shape(came, this.lines, p, this.next.style)
    if (!made) return
    if ('lines' in made) { this.#set(made.lines, made.at, undefined, false); return }
    const start = this.from - p.offset
    this.#keep()
    this.#replace(start + made.from, start + made.to, [made.runs])
    this.from = this.to = start + made.from + made.runs.reduce((n, r) => n + r.text.length, 0); this.chosen = made.next
  }

  // MARK: Changing it

  /** What a line is stays with its first letter. */
  #replace(gone: number, until: number, came: Run[][]) {
    const a = this.place(gone), b = this.place(until), A = this.lines[a.line]!, B = this.lines[b.line]!, head = split(A.runs, a.offset)[0], rest = split(B.runs, b.offset)[1]
    const all = this.#all && !gone && until === this.length, whole = until - gone > 1 && !gone && until === this.length, some = came.some(r => r.length), carry = isItem(A) ? text : A.block
    let first: Block = A.block, last: Block = came.at(-1)!.length ? carry : rest.length || b.line < this.lines.length - 1 ? isItem(B) ? text : B.block : carry
    if (all && isItem(A) || whole && !some && !isItem(A)) first = text
    else if (!some && came.length === 1 && b.line > a.line && !a.offset && !isItem(A) && rest.length) first = b.offset && isItem(B) ? text : B.block
    const made = came.map((runs, i): Line => ({ block: i === 0 ? first : i === came.length - 1 ? last : carry, runs: [...i === 0 ? head : [], ...runs, ...i === came.length - 1 ? rest : []] }))
    this.lines = this.lines.toSpliced(a.line, b.line - a.line + 1, ...made.map(l => ({ ...l, runs: merged(l.block.kind === 'code' ? l.runs.map(r => run(r.text)) : l.runs) })))
  }
  /** Replaces the lines that differ. */
  #set(lines: Line[], a: Place, b?: Place, renumber = true) {
    if (renumber) lines = renumbered(lines, this.lines)
    if (lines.length !== this.lines.length || alike(lines, this.lines)[0] < lines.length) { this.#keep(); this.lines = lines }
    this.from = this.at(a); this.to = b ? Math.max(this.from, this.at(b)) : this.from; this.chosen = undefined; this.#all = false
  }

  apply(f: Format) {
    const [a, b] = this.ends
    const style = ({ bold, italic, strikethrough: strike, code } as Partial<Record<Format, number>>)[f]
    // That one needs an address first.
    if (f === 'link') return
    if (style && (f !== 'code' || a.line === b.line && !this.isInCode)) { this.#toggle(style); return }
    const selected = this.from !== this.to, was = this.chosen
    this.#set(toggled(f === 'code' ? 'codeBlock' : f, this.lines, a.line, b.line), a, selected ? b : undefined)
    // Bold that was just turned on stays on when a list is started.
    if (!selected && !this.isInCode) this.chosen = was
  }
  #toggle(style: number) {
    const was = this.#style, on = !(was & style), { from, to } = this
    if (from === to) { if (!this.isInCode) { this.chosen = was ^ style; this.#going = undefined }; return }
    const a = this.place(from), b = this.place(to)
    this.#keep()
    this.lines = this.lines.map((l, i) => {
      if (i < a.line || i > b.line || l.block.kind === 'code') return l
      const s = i === a.line ? a.offset : 0, e = i === b.line ? b.offset : Infinity
      return { ...l, runs: merged([...split(l.runs, s)[0], ...slice(l.runs, s, e).map(r => run(r.text, on ? r.style | style : r.style & ~style, r.link)), ...split(l.runs, e)[1]]) }
    })
  }

  /** A new line without sending. */
  newLine() {
    if (this.from !== this.to) this.insert('')
    const made = newLine(this.lines, this.place(this.from))
    if (made) this.#set(made.lines, made.at); else this.insert('\n')
  }
  /** At the start of a line, deleting first takes away what the line is. */
  unformats(): boolean {
    const p = this.place(this.from), b = this.lines[p.line]!.block
    if (this.from !== this.to || p.offset || b.kind === 'text') return false
    // A line of code or a quote joins the one above it.
    if (!('depth' in b) && p.line && sameBlock(this.lines[p.line - 1]!.block, b)) return false
    this.#set(outdented(this.lines, p.line), p)
    return true
  }
  /** Tab in a list moves the item in, and ⇧Tab out. False anywhere else. */
  indent(by: number): boolean {
    const [a, b] = this.ends, moved = indented(this.lines, a.line, b.line, by)
    if (moved) { this.#set(moved, a, this.from !== this.to ? b : undefined); return true }
    if (by < 0 || !this.isInCode || a.line !== b.line) return false
    this.insert('    ')
    return true
  }
  /** An arrow past the top or bottom of everything leaves a block of code that has nothing beside it. */
  leaveCode(down: boolean): boolean {
    if (this.from !== this.to || this.from !== (down ? this.length : 0) || !this.isInCode) return false
    this.#set(this.lines.toSpliced(down ? this.lines.length : 0, 0, { block: text, runs: [] }), { line: down ? this.lines.length : 0, offset: 0 })
    return true
  }
  /** Puts words where the selection is, or in place of others, as a step of their own. */
  insert(words: string, from = this.from, to = this.to) {
    const style = from === this.from && to === this.to ? this.next.style : this.#here(from, to).style
    this.#keep()
    this.#replace(from, to, words.split('\n').map(s => s ? [run(s, style)] : []))
    this.from = this.to = from + words.length; this.chosen = undefined; this.#all = false
  }

  // MARK: Links

  /** The link at the insertion point, or the one thing selected. */
  get linkHere(): { address: string; from: number; to: number } | undefined {
    const p = this.place(this.from), l = this.lines[p.line]!, start = this.from - p.offset
    for (const at of [p.offset, p.offset - 1]) {
      const link = at >= 0 ? slice(l.runs, at, at + 1)[0]?.link : undefined
      if (!link) continue
      let from = 0, to = 0
      for (const r of l.runs) { if (r.link !== link) { if (to > at) break; from = to + r.text.length }; to += r.text.length }
      if (this.to <= start + to) return { address: link, from: start + from, to: start + to }
    }
  }
  /** What an address would be given to. */
  get linkTarget() { return this.linkHere ?? { from: this.from, to: this.to } }
  /** Nothing selected brings the address itself. Nothing at all takes the link away. */
  setLink(address?: string) {
    const { from, to } = this.linkTarget, style = this.next.style, a = this.place(from), b = this.place(to)
    const pieces = this.lines.slice(a.line, b.line + 1).map((l, i, all) => slice(l.runs, i ? 0 : a.offset, i === all.length - 1 ? b.offset : Infinity).map(r => run(r.text, r.style, address)))
    if (from === to) { if (!address) return; pieces[0] = [run(address.replace(/^mailto:/, ''), style, address)] }
    this.#keep()
    this.lines = this.lines.toSpliced(a.line, pieces.length, ...pieces.map((runs, i): Line => {
      const l = this.lines[a.line + i]!, made = [...i ? [] : split(l.runs, a.offset)[0], ...runs, ...i === pieces.length - 1 ? split(l.runs, b.offset)[1] : []]
      return { ...l, runs: merged(l.block.kind === 'code' ? made.map(r => run(r.text)) : made) }
    }))
    this.from = this.to = from + pieces.reduce((n, p) => n + p.reduce((n, r) => n + r.text.length, 0), pieces.length - 1); this.chosen = undefined
  }

  // MARK: Copying and pasting

  get selectedMarkdown(): string {
    const a = this.place(this.from), b = this.place(this.to), last = b.line > a.line && !b.offset ? b.line - 1 : b.line
    const picked = this.lines.slice(a.line, last + 1).map((l, i): Line => {
      const from = i ? 0 : a.offset, runs = slice(l.runs, from, a.line + i === b.line ? b.offset : Infinity)
      // Some words out of a list or a quote are only words.
      return { block: from && l.block.kind !== 'code' ? text : l.block, runs }
    }).filter((l, i) => i || l.runs.length || !a.offset)
    // A few words out of a line of code aren't a block.
    if (picked.length === 1 && picked[0]!.block.kind === 'code' && !same(picked[0]!, this.lines[a.line]!)) return markdownOf([{ block: text, runs: picked[0]!.runs }])
    return markdownOf(picked)
  }
  pastePlain(words: string) { this.#put(plain(lineEnds(words))) }
  /** `kept` is a message copied in Hilltop, and `rich` the same words from an app that has formatting. */
  paste(words: string, kept?: string, rich?: Line[]) {
    if (!this.isInCode && kept) { this.#put(linesOf(kept)); return }
    words = lineEnds(words)
    if (this.isInCode) { this.#put(plain(words)); return }
    const [a, b] = this.ends, address = this.from !== this.to && a.line === b.line && isAddress(words) ? addressIn(words.trim()) : undefined
    if (address) { this.setLink(address); return }
    // First as it came, then as it looks. Undo gives back the first.
    const old = this.lines, spot: [Place, Place] = [this.place(this.from), this.place(this.to)], made = shaped(words, rich)
    this.#put(plain(words))
    if (made) this.#put(made, old, spot)
  }
  #put(made: Line[], old = this.lines, [a, b]: [Place, Place] = [this.place(this.from), this.place(this.to)]) { const { lines, at } = put(made, old, a, b); this.#set(lines, at, undefined, false) }

  // MARK: Undoing

  get #now(): Moment { return { lines: this.lines, from: this.from, to: this.to, chosen: this.chosen } }
  #keep() { this.#past.push(this.#now); if (this.#past.length > 200) this.#past.shift(); this.#future = []; this.#going = undefined }
  /** Typing goes on from where it was. So does a correction, which changes the word just written. */
  #step(taking: boolean, until: number, came: string) {
    const g = this.#going
    if (!g || g.taking !== taking || this.from !== this.to || this.from !== g.end || until > g.end || came.includes('\n')) this.#keep()
    this.#going = { taking, end: 0 }
  }
  undo() { this.#restore(this.#past, this.#future) }
  redo() { this.#restore(this.#future, this.#past) }
  #restore(from: Moment[], to: Moment[]) {
    const m = from.pop()
    if (!m) return
    to.push(this.#now)
    this.lines = m.lines; this.from = m.from; this.to = m.to; this.chosen = m.chosen; this.#going = undefined; this.#all = false
  }
}

function straight(came: string, gone: string): string {
  if (gone === '-' && (came === '—' || came === '–')) return '--'
  return came.length !== 1 ? came : '“”„'.includes(came) ? '"' : '‘’‚'.includes(came) ? "'" : came
}
