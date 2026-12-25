import { inline as read } from './markdown.ts'

// Words with their formatting, as they look while being written. Markdown is how they're saved and sent. The same as RichText.swift.

export const bold = 1, italic = 2, strike = 4, code = 8
export interface Run { text: string; style: number; link?: string }
export type Block =
  | { kind: 'text' | 'quote' | 'code' }
  | { kind: 'heading'; level: number }
  | { kind: 'bullet'; depth: number }
  | { kind: 'number'; n: number; depth: number }
export interface Line { block: Block; runs: Run[] }

export const text: Block = { kind: 'text' }, inCode: Block = { kind: 'code' }, quoted: Block = { kind: 'quote' }
export const run = (text: string, style = 0, link?: string): Run => link ? { text, style, link } : { text, style }
export const words = (text: string): Line => ({ block: { kind: 'text' }, runs: text ? [run(text)] : [] })
export const codeLine = (text: string): Line => ({ block: inCode, runs: text ? [run(text)] : [] })
export const textOf = (l: Line) => l.runs.length === 1 ? l.runs[0]!.text : l.runs.map(r => r.text).join('')
export const isItem = (l: Line) => l.block.kind === 'bullet' || l.block.kind === 'number'
export const isBlank = (s: string) => !/\S/.test(s)

const sameRun = (a: Run, b: Run) => a.text === b.text && a.style === b.style && a.link === b.link
export const sameBlock = (a: Block, b: Block) => a.kind === b.kind && (a as { level?: number }).level === (b as { level?: number }).level && (a as { depth?: number }).depth === (b as { depth?: number }).depth && (a as { n?: number }).n === (b as { n?: number }).n
export const same = (a: Line, b: Line) => a === b || sameBlock(a.block, b.block) && a.runs.length === b.runs.length && a.runs.every((r, i) => sameRun(r, b.runs[i]!))
/** How many lines are the same at the start, and at the end. */
export function alike(a: Line[], b: Line[], most = Math.min(a.length, b.length)): [head: number, foot: number] {
  let head = 0, foot = 0
  while (head < most && same(a[head]!, b[head]!)) head++
  while (foot < most - head && same(a[a.length - 1 - foot]!, b[b.length - 1 - foot]!)) foot++
  return [head, foot]
}

export function merged(runs: Run[]): Run[] {
  const out: Run[] = []
  for (const r of runs) {
    const last = out.at(-1)
    if (!r.text) continue
    if (last && last.style === r.style && last.link === r.link) out[out.length - 1] = run(last.text + r.text, r.style, r.link)
    else out.push(r)
  }
  return out
}
/** Cuts a line in two. */
export function split(runs: Run[], at: number): [Run[], Run[]] {
  const before: Run[] = [], after: Run[] = []
  for (const r of runs) {
    const cut = Math.min(Math.max(at, 0), r.text.length)
    if (cut > 0) before.push({ ...r, text: r.text.slice(0, cut) })
    if (cut < r.text.length) after.push({ ...r, text: r.text.slice(cut) })
    at -= r.text.length
  }
  return [before, after]
}
export const isFormatted = (lines: Line[]) => lines.some(l => l.block.kind !== 'text' || l.runs.some(r => r.style || r.link))

/** Numbers that follow one another. A list keeps the number it starts with. */
function numbered(lines: Line[], kept: (i: number) => boolean = () => false): Line[] {
  let next: number[] = []
  return lines.map((l, i) => {
    const b = l.block
    if (b.kind === 'number') {
      const n = kept(i) ? b.n : next[b.depth] ?? b.n
      next = next.slice(0, b.depth); next[b.depth] = n + 1
      return n === b.n ? l : { ...l, block: { ...b, n } }
    }
    next = b.kind === 'bullet' ? next.slice(0, b.depth) : []
    return l
  })
}
/** Numbers the list that changed. One that skips, as in answers to questions 2, 4 and 7, keeps the numbers it has. */
export function renumbered(now: Line[], old: Line[]): Line[] {
  const [head, foot] = alike(old, now)
  let from = head, to = now.length - foot
  while (from > 0 && isItem(now[from - 1]!)) from--
  while (to < now.length && isItem(now[to]!)) to++
  const list = old.slice(from, old.length - now.length + to), steady = numbered(list).every((l, i) => same(l, list[i]!))
  return numbered(now, i => i < from || i >= to || !steady && (i < old.length && sameBlock(old[i]!.block, now[i]!.block) || i >= now.length - foot))
}

// MARK: From Markdown

/** The marks that open a block of code. A line with more of them further on is code among words. */
export const fenceOf = (line: string) => line.match(/^(`{3,})[^`]*$/)?.[1]

export function blockOf(line: string): [Block, string] {
  if (line.startsWith('> ')) return [quoted, line.slice(2)]
  if (line === '>') return [quoted, '']
  const title = line.match(/^(#{1,6}) (?=[^])/)
  if (title) return [{ kind: 'heading', level: title[1]!.length }, line.slice(title[0].length)]
  // 007 isn't a number to count on from.
  const item = line.match(/^( *)(?:[-*]|(\d|[1-9]\d{1,5})\.) /)
  if (!item) return [text, line]
  const depth = Math.min(Math.floor(item[1]!.length / 2), 4), rest = line.slice(item[0].length)
  return [item[2] ? { kind: 'number', n: +item[2], depth } : { kind: 'bullet', depth }, rest]
}
/** An address on its own is already its link. */
export const isItself = (text: string, link: string) => link === text || link === 'mailto:' + text || text.startsWith('www.') && (link === 'http://' + text || link === 'https://' + text)
export const inline = (s: string): Run[] => s ? merged(read(s).map(p => run(p.text, (p.bold ? bold : 0) | (p.italic ? italic : 0) | (p.strike ? strike : 0) | (p.code ? code : 0), p.link && !isItself(p.text, p.link) ? p.link : undefined))) : []

export function linesOf(markdown: string): Line[] {
  const out: Line[] = []
  let open: { marks: string; line: string; from: number } | undefined
  for (const line of markdown.split('\n')) {
    if (open) {
      if (line.trim() !== open.marks) { out.push(codeLine(line)); continue }
      // With nothing between them, the marks are only words.
      if (out.length === open.from) out.push(words(open.line), words(line))
      open = undefined
      continue
    }
    const marks = fenceOf(line)
    if (marks) { open = { marks, line, from: out.length }; continue }
    const [block, rest] = blockOf(line)
    out.push({ block, runs: inline(rest) })
  }
  if (open && out.length === open.from) out.push(words(open.line))
  return out
}

// MARK: To Markdown

/** What each line was written as, so typing in a long message only writes the line that changed. */
export type Known = Map<string, string>
const keyOf = (runs: Run[]) => runs.map(r => `${r.style}\x01${r.link ?? ''}\x01${r.text}`).join('\x02')

export function markdownOf(lines: Line[], known: Known = new Map()): string {
  const out: string[] = [], fresh: Known = new Map()
  const once = (key: string, make: () => string) => { const s = known.get(key) ?? make(); fresh.set(key, s); return s }
  const said = (l: Line) => { const runs = l.runs.map(r => r.link && isItself(r.text, r.link) ? run(r.text, r.style) : r); return once(keyOf(runs), () => written(runs)) }
  for (let i = 0; i < lines.length;) {
    const line = lines[i]!, b = line.block
    let end = i + 1
    if (b.kind === 'code') {
      while (lines[end]?.block.kind === 'code') end++
      const block = lines.slice(i, end).map(textOf)
      // The fence is longer than any inside it.
      const fence = '`'.repeat(Math.max(3, ...block.map(s => s.match(/^\s*(`*)/)![1]!.length + 1)))
      out.push(fence, ...block, fence)
    } else if (b.kind === 'quote' || b.kind === 'text' && !isBlank(textOf(line))) {
      // Lines with none empty between them are read together, as one paragraph or one quote.
      while (end < lines.length && lines[end]!.block.kind === b.kind && (b.kind === 'quote' || !isBlank(textOf(lines[end]!)))) end++
      const group = lines.slice(i, end), alone = group.map(l => kept(said(l), b))
      const together = couldPair(alone) ? once('\x03' + b.kind + group.map(l => keyOf(l.runs)).join('\n'), () => apart(group, alone).join('\n')).split('\n') : alone
      out.push(...b.kind === 'quote' ? together.map(s => '> ' + s) : together)
    } else if (b.kind === 'text') out.push(said(line))
    else if (b.kind === 'heading') out.push(line.runs.length ? '#'.repeat(b.level) + ' ' + said(line) : '')
    else if (b.kind === 'bullet' || b.kind === 'number') out.push('  '.repeat(b.depth) + (b.kind === 'bullet' ? '- ' : b.n + '. ') + said(line))
    i = end
  }
  known.clear()
  for (const [k, v] of fresh) known.set(k, v)
  return out.join('\n')
}

/** A ` on one line and a ` on the next would make code of everything between them. */
function couldPair(lines: string[]): boolean {
  if (lines.length < 2) return false
  const seen: Record<string, number> = {}
  for (const [n, line] of lines.entries()) {
    // A link's address, or a \ that would take the line break with it.
    if (/\]\(|\]:|</.test(line) || line.endsWith('\\') && n < lines.length - 1) return true
    for (const mark of '`*_~') if (line.includes(mark) && (seen[mark] = (seen[mark] ?? 0) + 1) > 1) return true
  }
  return false
}
const equal = (a: Run[], b: Run[]) => a.length === b.length && a.every((r, i) => sameRun(r, b[i]!))
/** The same lines, escaped if reading them together would show something else. */
function apart(lines: Line[], alone: string[]): string[] {
  const whole = alone.join('\n')
  // Reading a long one again for every key would be slow, and escaping is always safe.
  if (whole.length <= 4000 && equal(inline(whole), merged(alone.flatMap((s, i) => i ? [run('\n'), ...inline(s)] : inline(s))))) return alone
  return lines.map((l, i) => {
    // Bold that ends in a space is written without it, as it is on its own. A link keeps its address.
    const shown = inline(alone[i]!), careful = [l.runs, l.runs.flatMap(tightened)].map(r => mark(merged(r), true)).find(s => equal(inline(s), shown))
    return kept(careful ?? escaped(textOf(l)), l.block)
  })
}
/** Words that only look like a list, a quote or a fence stay words. */
function kept(s: string, as: Block): string {
  if (as.kind !== 'text' || blockOf(s)[0].kind === 'text' && !fenceOf(s)) return s
  const at = s.search(/[^ ]/)
  return /\d/.test(s[at]!) ? s.replace('.', '\\.') : s.slice(0, at) + '\\' + s.slice(at)
}

/** Plain words go as they are. Escapes are added only where reading it back would show something else. */
export function written(runs: Run[]): string {
  const want = merged(runs), plain = want.map(r => r.text).join('')
  if (!want.some(r => r.style || r.link) && !/[*_~`[\]<>&\\!]/.test(plain)) return plain
  for (const careful of [false, true]) { const s = mark(want, careful); if (equal(inline(s), want)) return s }
  // Spaces and punctuation at the edge of bold can't always be bold in Markdown. Try without.
  const trimmed = merged(want.flatMap(tightened)), s = mark(trimmed, false)
  if (equal(inline(s), trimmed)) return s
  const careful = mark(trimmed, true)
  if (inline(careful).map(r => r.text).join('') === plain) return careful
  // Some overlaps can't be written at all. The words matter more than how they look.
  return escaped(plain)
}
function tightened(r: Run): Run[] {
  if (!r.style || r.style & code) return [r]
  const [, head, body, tail] = r.text.match(/^([\s\p{P}\p{S}]*)([^]*?)([\s\p{P}\p{S}]*)$/u)!
  return body ? [run(head!, 0, r.link), run(body, r.style, r.link), run(tail!, 0, r.link)] : [run(r.text, 0, r.link)]
}
function mark(runs: Run[], careful: boolean): string {
  const marks: [number, string][] = [[bold, '**'], [italic, '*'], [strike, '~~']]
  let out = '', open: [number, string][] = [], link: string | undefined
  const close = (style: number) => {
    for (;;) {
      const i = open.findIndex(m => !(style & m[0]))
      if (i < 0) return
      for (const m of open.slice(i).reverse()) out += m[1]
      const again = open.slice(i + 1).filter(m => style & m[0])
      open = [...open.slice(0, i), ...again]
      for (const m of again) out += m[1]
    }
  }
  const lasts = (n: number, m: number) => { let i = n; while (runs[i] && runs[i]!.style & m && runs[i]!.link === runs[n]!.link) i++; return i - n }
  for (const [n, r] of runs.entries()) {
    if (link) { out += `](${target(link)})`; link = undefined }
    close(r.style)
    // What lasts longest opens first, so marks nest.
    for (const m of marks.filter(m => r.style & m[0] && !open.some(o => o[0] === m[0])).sort((a, b) => lasts(n, b[0]) - lasts(n, a[0]))) { out += m[1]; open.push(m) }
    if (r.link) { out += '['; link = r.link }
    out += r.style & code ? ticked(r.text) : careful ? escaped(r.text) : r.text
  }
  if (link) out += `](${target(link)})`
  close(0)
  return out
}
const target = (link: string) => /[ ()<>]/.test(link) ? '<' + link.replaceAll('>', '%3E').replaceAll('<', '%3C') + '>' : link
function escaped(s: string): string {
  let out = ''
  for (let i = 0; i < s.length;) {
    // An address is read as it stands, so a \ inside one would show. It goes in < > instead.
    const scheme = s[i] === 'h' && s.slice(i, i + 8).match(/^https?:\/\//)?.[0]
    if (scheme) {
      const address = s.slice(i).match(/^[^\s<>]+/)![0].replace(/[^\p{L}\p{N}/]+$/u, '')
      if (address.length > scheme.length && !/&#?[A-Za-z0-9]+;/.test(address)) { out += `<${address}>`; i += address.length } else { out += scheme.replace(':', '\\:'); i += scheme.length }
      continue
    }
    if (s.startsWith('www.', i)) { out += 'www\\.'; i += 4; continue }
    const within = s[i] === '_' && /[\p{L}\p{N}]$/u.test(out.slice(-2)) && /^[\p{L}\p{N}]/u.test(s.slice(i + 1, i + 3))
    out += /[*_~`[\]<>&\\!]/.test(s[i]!) && !within ? '\\' + s[i] : s[i]
    i++
  }
  return out
}
function ticked(s: string): string {
  const fence = '`'.repeat(Math.max(0, ...(s.match(/`+/g) ?? []).map(m => m.length)) + 1)
  const pad = s.startsWith('`') || s.endsWith('`') || s.startsWith(' ') && s.endsWith(' ') && /[^ ]/.test(s) ? ' ' : ''
  return fence + pad + s + pad + fence
}
