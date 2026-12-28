import { addressIn, differs, isGitHub, nameOf, opens, shown } from './links.ts'

// The parts of a message that are laid out differently, as in MessageBlock.swift.

export interface Item { marker: string; text: string; depth: number }
export type Edge = 'left' | 'center' | 'right'
export type Block =
  | { kind: 'heading'; text: string }
  | { kind: 'paragraph'; text: string }
  | { kind: 'quote'; text: string }
  | { kind: 'list'; items: Item[] }
  | { kind: 'code'; code: string; language: string }
  | { kind: 'table'; header: string[]; edges: Edge[]; rows: string[][] }

/** Thousands of pieces would hold up everyone's app. Beyond this a message is shown as it was written. */
export const mostPieces = 1000, mostCells = 400

const fenceOf = (line: string) => line.match(/^(`{3,})[^`]*$/)?.[1]
const headingOf = (line: string) => line.match(/^#{1,6} ([^]+)$/)?.[1]
function itemOf(line: string): Item | undefined {
  const m = line.match(/^( *)(?:([-*])|(\d+)\.) (.*)$/)
  if (!m) return
  return { marker: m[2] ? '•' : m[3] + '.', text: m[4]!, depth: Math.min(Math.floor(m[1]!.length / 2), 4) }
}

export function blocks(text: string): Block[] {
  const out: Block[] = [], lines = text.split('\n')
  let paragraph: string[] = [], items: Item[] = [], said: string[] = []
  const flush = () => {
    if (paragraph.length) out.push({ kind: 'paragraph', text: paragraph.join('\n') })
    if (items.length) out.push({ kind: 'list', items })
    if (said.length) out.push({ kind: 'quote', text: said.join('\n') })
    paragraph = []; items = []; said = []
  }
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]!, fence = fenceOf(line)
    if (fence) {
      flush()
      const code: string[] = [], language = line.trim().slice(fence.length).trim().split(/\s/)[0]!
      // Only the marks that opened it close it. One that never closes is still code.
      for (i++; i < lines.length; i++) {
        const marks = lines[i]!.trim()
        if (marks.startsWith(fence) && /^`+$/.test(marks)) break
        code.push(lines[i]!)
      }
      out.push({ kind: 'code', code: code.join('\n'), language })
      continue
    }
    const table = tableAt(lines, i), heading = headingOf(line), item = itemOf(line)
    if (line.startsWith('> ') || line === '>') { if (!said.length) flush(); said.push(line.slice(2)) }
    else if (table) { flush(); out.push(table); i += table.rows.length + 1 }
    else if (heading) { flush(); out.push({ kind: 'heading', text: heading }) }
    else if (item) { if (!items.length) flush(); items.push(item) }
    else if (!line.trim()) flush()
    else { if (!paragraph.length) flush(); paragraph.push(line) }
  }
  flush()
  return out
}

function tableAt(lines: string[], i: number): Extract<Block, { kind: 'table' }> | undefined {
  const first = lines[i]!, second = lines[i + 1]
  if (second === undefined || !first.includes('|') || !second.includes('-')) return
  const header = cells(first), dashes = cells(second)
  if (header.length !== dashes.length || header.length > 30 || !(second.includes('|') || header.length === 1) || !dashes.every(d => /^:?-+:?$/.test(d))) return
  const edges = dashes.map((d): Edge => d.endsWith(':') ? d.startsWith(':') ? 'center' : 'right' : 'left'), rows: string[][] = []
  for (let n = i + 2; n < lines.length && lines[n]!.includes('|') && !fenceOf(lines[n]!); n++) {
    const c = cells(lines[n]!)
    rows.push(header.map((_, k) => c[k] ?? ''))
  }
  return { kind: 'table', header, edges, rows }
}

/** A | inside code or after a \ belongs to the words. */
function cells(line: string): string[] {
  const out = ['']
  let inCode = false
  const add = (s: string) => { out[out.length - 1] += s }
  const s = line.trim()
  for (let i = 0; i < s.length; i++) {
    const c = s[i]!
    if (c === '\\' && !inCode && i + 1 < s.length) { add(s[++i] === '|' ? '|' : '\\' + s[i]); continue }
    if (c === '`') inCode = !inCode
    if (c === '|' && !inCode) out.push(''); else add(c)
  }
  const all = out.map(c => c.trim())
  if (all.length > 1 && all[0] === '') all.shift()
  if (all.length > 1 && all.at(-1) === '') all.pop()
  return all
}

export interface Span { text: string; bold?: boolean; italic?: boolean; strike?: boolean; code?: boolean; link?: string; mention?: boolean }
interface Mark { ch: string; n: number; was: number; opens: boolean; closes: boolean }
type Token = { span: Span; mark?: undefined } | { mark: Mark; span?: undefined }

const entities: Record<string, string> = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0' }
const punctuation = /[!-/:-@[-`{-~\p{P}\p{S}]/u

/** The words of a line with their formatting, before mentions and names are looked for. */
export function inline(s: string, link?: string): Span[] {
  const tokens: Token[] = []
  let plain = ''
  const flush = () => { if (plain) tokens.push({ span: { text: plain, link } }); plain = '' }
  const put = (span: Span) => { flush(); tokens.push({ span }) }
  for (let i = 0; i < s.length;) {
    const c = s[i]!, rest = () => s.slice(i)
    if (c === '\\' && i + 1 < s.length && /[!-/:-@[-`{-~]/.test(s[i + 1]!)) { plain += s[i + 1]; i += 2; continue }
    if (c === '`') {
      const n = rest().match(/^`+/)![0].length
      let end = i + n
      for (;;) {
        end = s.indexOf('`', end)
        if (end < 0) break
        const m = s.slice(end).match(/^`+/)![0].length
        if (m === n) break
        end += m
      }
      if (end < 0) { plain += s.slice(i, i + n); i += n; continue }
      let code = s.slice(i + n, end).replace(/\n/g, ' ')
      if (/^ .*[^ ].* $/.test(code)) code = code.slice(1, -1)
      put({ text: code, code: true, link }); i = end + n; continue
    }
    if (c === '&') {
      const m = rest().match(/^&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|(\w{2,8}));/)
      const code = m?.[1] ? parseInt(m[1]) : m?.[2] ? parseInt(m[2], 16) : undefined
      const found = m?.[3] ? entities[m[3]] : code !== undefined && code <= 0x10ffff ? clean(String.fromCodePoint(code || 0xfffd)) : undefined
      if (found) { plain += found; i += m![0].length; continue }
    }
    if (c === '<' && !link) {
      const m = rest().match(/^<((?:https?:\/\/|mailto:)[^\s<>]+|[\w.+-]+@[\w-]+(?:\.[\w-]+)+)>/i)
      if (m) { put({ text: m[1]!, link: addressIn(m[1]!) }); i += m[0].length; continue }
    }
    if ((c === '[' || (c === '!' && s[i + 1] === '[')) && !link) {
      const at = c === '!' ? i + 1 : i, close = closing(s, at)
      const m = close > 0 ? s.slice(close + 1).match(/^\(\s*(?:<([^<>\n]*)>|([^\s()]*(?:\([^\s()]*\)[^\s()]*)*))(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)/) : null
      if (m) {
        flush()
        const inside = inline(s.slice(at + 1, close), (m[1] ?? m[2]) || undefined)
        tokens.push(...inside.map(span => ({ span: c === '!' ? { ...span, link: undefined } : span })))
        i = close + 1 + m[0].length; continue
      }
    }
    if (c === '*' || c === '_' || c === '~') {
      const n = rest().match(c === '*' ? /^\*+/ : c === '_' ? /^_+/ : /^~+/)![0].length
      // cmark looks past a ~ for what is beside a * or a _.
      const past = c === '~' ? '' : '~'
      let b = i - 1, a = i + n
      while (s[b] === past) b--
      while (s[a] === past) a++
      const before = s[b] ?? ' ', after = s[a] ?? ' '
      const space = (x: string) => /\s/.test(x), mark = (x: string) => punctuation.test(x)
      const left = !space(after) && (!mark(after) || space(before) || mark(before)), right = !space(before) && (!mark(before) || space(after) || mark(after))
      flush()
      if (c === '~' && n > 2) tokens.push({ span: { text: s.slice(i, i + n), link } })
      else tokens.push({ mark: { ch: c, n, was: n, opens: left && (c !== '_' || !right || mark(before)), closes: right && (c !== '_' || !left || mark(after)) } })
      i += n; continue
    }
    if (!link && /[hHwW]/.test(c) && !/[\p{L}\p{N}]/u.test(s[i - 1] ?? ' ')) {
      const m = rest().match(/[\s*_~(]/.test(s[i - 1] ?? ' ') ? /^(?:https?:\/\/|www\.)[^\s<]+/i : /^https?:\/\/[^\s<]+/i)
      if (m) {
        // What ends the sentence isn't part of the address, nor a bracket that was opened before it.
        let a = m[0]
        for (;;) {
          const was = a
          a = a.replace(/(?:[?!.,:*_~'";]|&\w+;)+$/, '')
          if (a.endsWith(')') && a.split(')').length > a.split('(').length) a = a.slice(0, -1)
          if (a === was) break
        }
        const to = addressIn(a)
        if (to) { put({ text: a, link: to }); i += a.length; continue }
      }
    }
    if (c === '@' && !link) {
      const name = plain.match(/[\w.+-]+$/)?.[0], host = rest().match(/^@([\w-]+(?:\.[\w-]+)+)/)?.[0]
      if (name && host) { plain = plain.slice(0, -name.length); put({ text: name + host, link: 'mailto:' + name + host }); i += host.length; continue }
    }
    plain += c; i++
  }
  flush()
  return emphasize(tokens, link)
}

/** Where the bracket that opens at `at` closes. */
function closing(s: string, at: number): number {
  let deep = 0
  for (let i = at; i < s.length; i++) {
    if (s[i] === '\\') i++
    else if (s[i] === '`') { const m = s.slice(i).match(/^(`+)(?!`)[^]*?[^`]\1(?!`)/); if (m) i += m[0].length - 1 }
    else if (s[i] === '[') deep++
    else if (s[i] === ']' && --deep === 0) return i
  }
  return -1
}

/** Pairs the marks the way the apps' reader does, which is cmark. */
function emphasize(tokens: Token[], link?: string): Span[] {
  const plain = (from: number, to: number) => { for (let i = from; i <= to; i++) { const m = tokens[i]!.mark; if (m) m.opens = m.closes = false } }
  for (let c = 0; c < tokens.length; c++) {
    const close = tokens[c]!.mark
    if (!close?.closes) continue
    for (let o = c - 1; o >= 0 && close.n > 0; o--) {
      const open = tokens[o]!.mark
      if (!open?.opens || open.ch !== close.ch || !open.n) continue
      if (close.ch === '~') {
        // The nearest one is the only one it could go with.
        if (open.n === close.n) { style(o, c, 'strike'); open.n = close.n = 0 }
        plain(o, c)
        break
      }
      if ((open.closes || close.opens) && (open.was + close.was) % 3 === 0) continue
      const use = Math.min(2, open.n, close.n)
      style(o, c, use === 2 ? 'bold' : 'italic')
      plain(o + 1, c - 1)
      open.n -= use; close.n -= use
      if (open.n) o++
    }
  }
  function style(o: number, c: number, as: 'bold' | 'italic' | 'strike') {
    for (let i = o + 1; i < c; i++) {
      const t = tokens[i]!
      if (t.span) t.span[as] = true; else if (t.mark.n) tokens[i] = { span: { text: t.mark.ch.repeat(t.mark.n), link, [as]: true } }
    }
  }
  const out: Span[] = []
  for (const t of tokens) {
    const span = t.span ?? { text: t.mark.ch.repeat(t.mark.n), link }, last = out.at(-1)
    if (!span.text) continue
    if (last && !last.code && !span.code && last.bold === span.bold && last.italic === span.italic && last.strike === span.strike && last.link === span.link) last.text += span.text
    else out.push({ ...span })
  }
  return out
}

/** The words of a line as they are shown: addresses by their names, and mentions of `names` marked. */
export function words(text: string, names: string[] = []): Span[] {
  const out: Span[] = []
  const spans = inline(text)
  for (let i = 0; i < spans.length; i++) {
    const s = spans[i]!
    if (!s.link) { out.push(...mentions(s, names, spans[i - 1]?.code ? undefined : spans[i - 1]?.text.at(-1), spans[i + 1]?.code ? undefined : spans[i + 1]?.text[0])); continue }
    const from = i
    while (spans[i + 1]?.link === s.link) i++
    const part = spans.slice(from, i + 1), said = part.map(p => p.text).join('')
    if (!opens(s.link)) { out.push(...part.map(p => ({ ...p, link: undefined }))); continue }
    const name = said === s.link || addressIn(said) === s.link ? isGitHub(s.link) ? nameOf(s.link) : undefined : undefined
    if (name) { out.push({ ...s, text: name }); continue }
    out.push(...part)
    // Words that name one place and go to another say where they really go.
    const real = differs(said, s.link)
    if (real) out.push({ text: ` (${real})` })
  }
  return out
}

function mentions(s: Span, names: string[], before?: string, after?: string): Span[] {
  if (s.code || !names.length || !s.text.includes('@')) return [s]
  const startWord = /[\p{L}\p{N}_]/u, endWord = /[\p{L}\p{N}_/]/u
  const pattern = new RegExp('(?<![\\p{L}\\p{N}_])@(?:' + [...names].sort((a, b) => b.length - a.length).map(n => n.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|') + ')(?![\\p{L}\\p{N}_/])', 'giu')
  const out: Span[] = []
  let at = 0
  for (const m of s.text.matchAll(pattern)) {
    if (m.index === 0 && before && startWord.test(before)) continue
    if (m.index + m[0].length === s.text.length && after && endWord.test(after)) continue
    if (m.index > at) out.push({ ...s, text: s.text.slice(at, m.index) })
    out.push({ ...s, text: m[0], mention: true })
    at = m.index + m[0].length
  }
  if (at < s.text.length) out.push({ ...s, text: s.text.slice(at) })
  return out
}

/** The words of a line without their formatting. */
export const said = (text: string) => words(text).map(s => s.text).join('')

/** The first words of a message, on one line and without formatting. */
export function gist(text: string): string {
  const b = blocks(text.length > 4000 ? text.slice(0, 4000) : text)[0]
  if (!b) return ''
  const first = b.kind === 'list' ? said(b.items[0]!.text) : b.kind === 'code' ? b.code.split('\n')[0]! : b.kind === 'table' ? b.header.map(said).join(', ') : said(b.text)
  return first.replace(/\s*\n\s*/g, ' ')
}

export const codesIn = (text: string) => text.includes('```') ? blocks(text).flatMap(b => b.kind === 'code' ? [b.code] : []) : []

/** The address of every link in it once, in the order they come. */
export function linksIn(text: string): string[] {
  if (!/:\/\/|www\.|@|\]\(/.test(text)) return []
  const lines = blocks(text).flatMap(b => b.kind === 'list' ? b.items.map(i => i.text) : b.kind === 'table' ? [...b.header, ...b.rows.flat()] : b.kind === 'code' ? [] : [b.text])
  return [...new Set(lines.flatMap(l => inline(l).flatMap(s => s.link && opens(s.link) ? [s.link] : [])))]
}

/** Where a tooltip says the links go, unless the words already do. */
export const placesOf = (spans: Span[]) => {
  const links = spans.filter((s, i) => s.link && spans[i - 1]?.link !== s.link && s.text !== shown(s.link))
  return links.map(s => links.length === 1 ? shown(s.link!) : `${s.text}: ${shown(s.link!)}`).join('\n')
}

/**
 * Text someone else wrote, safe to show or copy. Control characters and the marks that reverse or hide the direction of
 * text can make it read as something it isn't, so each becomes a visible \ufffd. The command has the same list.
 */
export const clean = (s: string) => unsafe.test(s) ? s.replace(/\r\n/g, '\n').replace(allUnsafe, '\ufffd') : s
const list = '[\\0-\\x08\\x0b-\\x1f\\x7f-\\x9f\\u061c\\u200e\\u200f\\u2028-\\u202e\\u2066-\\u2069\\ufeff]'
const unsafe = new RegExp(list), allUnsafe = new RegExp(list, 'g')
