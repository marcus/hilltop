import { isCode, languages } from './code.ts'
import { addressIn } from './links.ts'
import { blockOf, bold, code, codeLine, inCode, isBlank, isFormatted, isItem, italic, linesOf, merged, quoted, run, split, strike, text, textOf, words, type Block, type Line, type Run } from './rich.ts'

// The rules for writing: which symbols step aside, how a list goes on and what a paste becomes. The same as Typing.swift, which
// is where they are decided. test/writing.json has the cases both are held to. A bullet isn't part of the text here.

export type Format = 'bold' | 'italic' | 'strikethrough' | 'link' | 'bullets' | 'numbers' | 'quote' | 'code' | 'codeBlock'
/** A place in a line, counted from where its words start. */
export interface Place { line: number; offset: number }

export const slice = (runs: Run[], from: number, to: number) => split(split(runs, to)[0], from)[1]
export const plainRuns = (runs: Run[]) => { const s = runs.map(r => r.text).join(''); return s ? [run(s)] : [] }
export const isKind = (b: Block, f: Format) => b.kind === ({ bullets: 'bullet', numbers: 'number', quote: 'quote', codeBlock: 'code' } as Record<string, string>)[f]

// MARK: Buttons

export function toggled(f: Format, lines: Line[], a: number, b: number): Line[] {
  const off = lines.slice(a, b + 1).every(l => isKind(l.block, f))
  return lines.map((l, i) => {
    if (i < a || i > b) return l
    const depth = 'depth' in l.block ? l.block.depth : 0
    if (off) return { ...l, block: text }
    if (f === 'bullets') return { ...l, block: { kind: 'bullet', depth } }
    if (f === 'numbers') return { ...l, block: { kind: 'number', n: 1, depth } }
    return f === 'quote' ? { ...l, block: quoted } : { block: inCode, runs: plainRuns(l.runs) }
  })
}

// MARK: Typing

const pairs: [string, number][] = [['***', bold | italic], ['___', bold | italic], ['**', bold], ['__', bold], ['~~', strike], ['`', code], ['*', italic], ['_', italic], ['~', strike]]

export type Shape =
  /** The line is something else now. A number someone typed is the one they mean, so these keep theirs. */
  | { lines: Line[]; at: Place }
  /** These words are formatted. `next` is what comes after them, when that isn't the same. */
  | { from: number; to: number; runs: Run[]; next?: number }

/** What the key just typed makes of the symbols before it. `style` is what was being typed in. */
export function shape(typed: string, lines: Line[], at: Place, style: number): Shape | undefined {
  const line = lines[at.line]!, before = textOf(line).slice(0, at.offset)
  if (line.block.kind === 'code') return
  if (line.block.kind === 'text' && (typed === ' ' || typed === '`')) {
    const [block, rest] = blockOf(before), title = before.match(/^(#{1,6}) $/)
    // Three marks make a block. A fourth would be part of the code.
    const made: Block | undefined = typed === '`' ? before === '```' ? inCode : undefined : block.kind !== 'text' && !rest ? block : title ? { kind: 'heading', level: title[1]!.length } : undefined
    if (made) {
      const after = split(line.runs, at.offset)[1]
      return { lines: lines.with(at.line, { block: made, runs: made === inCode ? plainRuns(after) : after }), at: { line: at.line, offset: 0 } }
    }
  }
  if (typed === ')') {
    const m = before.match(/\[([^[\]]+)\]\(([^\s()]+)\)$/), address = m && addressIn(m[2]!)
    if (address) return { from: m.index!, to: at.offset, runs: slice(line.runs, m.index! + 1, m.index! + 1 + m[1]!.length).map(r => run(r.text, r.style, address)) }
  }
  if (!'*_~`'.includes(typed)) return
  for (const [mark, made] of pairs) {
    if (!before.endsWith(mark) || !mark.endsWith(typed)) continue
    const m = mark.length, end = before.length - m, open = end > m ? before.lastIndexOf(mark, end - m) : -1
    if (open < 0 || open + m >= end) continue
    const inside = before.slice(open + m, end)
    // `2 * 3 *` and snake_case stay as they are. So does the first half of `**bold**`.
    if (/^\s|\s$/.test(inside) || m === 1 && mark !== '`' && (inside[0] === mark || inside.at(-1) === mark)) continue
    if (open > 0 && (before[open - 1] === mark[0] || mark !== '`' && /[\p{L}\p{N}]$/u.test(before.slice(Math.max(0, open - 2), open)))) continue
    if (slice(line.runs, open, open + 1)[0]!.style & code) continue
    return { from: open, to: at.offset, runs: slice(line.runs, open + m, end).map(r => run(r.text, made === code ? code : r.style | made, r.link)), next: style & ~made }
  }
}

/** A new line. Lists, quotes and code go on, and an empty line ends them. Nothing when it's an ordinary line break. */
export function newLine(lines: Line[], at: Place): { lines: Line[]; at: Place } | undefined {
  const line = lines[at.line]!, b = line.block, empty = !line.runs.length
  const cut = (next: Block) => { const [head, rest] = split(line.runs, at.offset); return { lines: lines.toSpliced(at.line, 1, { ...line, runs: head }, { block: next, runs: rest }), at: { line: at.line + 1, offset: 0 } } }
  if (isItem(line) && empty) return { lines: outdented(lines, at.line), at }
  if (b.kind === 'bullet') return cut(b)
  if (b.kind === 'number') return cut({ ...b, n: b.n + 1 })
  if (b.kind === 'quote' && empty) return { lines: lines.with(at.line, { ...line, block: text }), at }
  // The line after a heading is ordinary.
  if (b.kind === 'heading') return cut(text)
  if (b.kind !== 'code') return
  const alone = lines[at.line - 1]?.block.kind !== 'code', last = lines[at.line + 1]?.block.kind !== 'code'
  // Someone who writes ```swift means the language, not a line of code.
  if (alone && last && languages.has(textOf(line).toLowerCase())) return { lines: lines.with(at.line, { ...line, runs: [] }), at: { line: at.line, offset: 0 } }
  if (!empty || !last || alone || lines[at.line - 1]!.runs.length) return
  return { lines: lines.toSpliced(at.line - 1, 2, { block: text, runs: [] }), at: { line: at.line - 1, offset: 0 } }
}

export function outdented(lines: Line[], i: number): Line[] {
  const b = lines[i]!.block
  return lines.with(i, { ...lines[i]!, block: 'depth' in b && b.depth ? { ...b, depth: b.depth - 1 } : text })
}
/** Moves items in or out. Nothing when there are none. */
export function indented(lines: Line[], a: number, b: number, by: number): Line[] | undefined {
  if (!lines.slice(a, b + 1).some(isItem)) return
  const to = (d: number) => Math.min(Math.max(d + by, 0), 4)
  return lines.map((l, i) => i < a || i > b || !('depth' in l.block) ? l : { ...l, block: l.block.kind === 'number' ? { ...l.block, n: 1, depth: to(l.block.depth) } : { ...l.block, depth: to(l.block.depth) } })
}

// MARK: Pasting

/** The words as they are, symbols and all. */
export const plain = (s: string): Line[] => s.split('\n').map(words)
export const lineEnds = (s: string) => s.replace(/\r\n|[\r\u2028\u2029]/g, '\n')
export function codeLines(s: string): Line[] {
  const lines = s.split('\n')
  while (lines.length > 1 && isBlank(lines.at(-1)!)) lines.pop()
  while (lines.length > 1 && isBlank(lines[0]!)) lines.shift()
  return lines.map(codeLine)
}
/** What pasted words look like, when that isn't plain. `rich` is the same from an app that has formatting. */
export function shaped(s: string, rich?: Line[]): Line[] | undefined {
  if (rich) return rich
  const marked = linesOf(s)
  if (marked.some(l => l.block.kind === 'code')) return marked
  if (isCode(s)) return codeLines(s)
  return isFormatted(marked) ? marked : undefined
}
/** Puts lines between two places. Words join the line they land in. A list, a quote or code keeps its own lines. */
export function put(made: Line[], lines: Line[], a: Place, b: Place): { lines: Line[]; at: Place } {
  const into = lines[a.line]!.block, head = split(lines[a.line]!.runs, a.offset)[0], rest = split(lines[b.line]!.runs, b.offset)[1]
  let mid = into.kind === 'code' ? made.map(l => ({ block: inCode, runs: plainRuns(l.runs) })) : [...made]
  const first = mid[0]!.block
  if (first.kind === 'text' || into.kind === 'code' || !head.length && JSON.stringify(into) === JSON.stringify(first)) {
    mid[0] = { block: into, runs: [...head, ...mid[0]!.runs] }
    // More lines of plain words in a quote are the same quote.
    if (into.kind === 'quote') mid = mid.map(l => l.block.kind === 'text' ? { ...l, block: quoted } : l)
  } else if (head.length || into.kind !== 'text') mid.unshift({ block: into, runs: head })
  const last = mid.at(-1)!
  let at: Place = { line: a.line + mid.length - 1, offset: textOf(last).length }
  // Somewhere to go on writing, after the code.
  if (into.kind !== 'code' && last.block.kind === 'code') { mid.push({ block: text, runs: rest }); at = { line: at.line + 1, offset: 0 } }
  else mid[mid.length - 1] = { ...last, runs: [...last.runs, ...rest] }
  return { lines: lines.toSpliced(a.line, b.line - a.line + 1, ...mid.map(l => ({ ...l, runs: merged(l.runs) }))), at }
}
