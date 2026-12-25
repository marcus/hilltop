import { alike, isBlank, isItem, linesOf, markdownOf, sameBlock, text, textOf, type Block, type Line } from './rich.ts'

// The list in a message box that goes with the numbers on its pictures. Item 2 says what number 2 is about. The same as NumberedList.swift.

const number = (n: number): Block => ({ kind: 'number', n, depth: 0 }), blank = (l: Line) => isBlank(textOf(l)), isTop = (l: Line) => l.block.kind === 'number' && l.block.depth === 0
const empty = (): Line => ({ block: text, runs: [] }), isEmpty = (l?: Line) => l?.block.kind === 'text' && blank(l)

/**
 * Makes room for new numbers and takes away the ones that have gone. What someone wrote is never lost: the words of a number that went
 * stand on their own after the list. `at` is the line where our list begins. Without one, or when the list no longer fits its numbers,
 * the message stays as it is, because a list in it may be someone's own.
 */
export function follow(draft: string, at: number | undefined, old: string[], now: string[]): { draft: string; at?: number } {
  if (old.length === now.length && old.every((id, i) => id === now[i])) return { draft, at }
  const lines = draft ? linesOf(draft) : [], fresh = (): Line => ({ block: number(1), runs: [] })
  let from: number, to: number, made: Line[], orphans: Line[] = [], more: Line[][] = []
  if (!old.length) {
    // One with as many items was probably written about the same things.
    if (lines.some((_, i) => { const end = find(lines, i); return end !== undefined && items(lines.slice(i, end)).length === now.length })) return { draft }
    // After the words, on the empty line someone left for more.
    from = isEmpty(lines.at(-1)) ? lines.length - 1 : lines.length; to = lines.length
    made = now.map(fresh)
  } else {
    const end = at === undefined ? undefined : find(lines, at)
    if (at === undefined || end === undefined) return { draft }
    // Each item with what is indented under it. Items someone added by hand stay at the end.
    const list = lines.slice(at, end), all = items(list)
    if (all.length < old.length && !list.every(blank)) return { draft }
    from = at; to = end; more = all.slice(old.length)
    const mine = new Map(old.flatMap((id, i) => all[i] ? [[id, all[i]] as const] : []))
    made = now.flatMap(id => { const has = mine.get(id); mine.delete(id); return has ?? [fresh()] })
    orphans = [...mine.values()].filter(item => !item.every(blank)).flatMap(([first, ...rest]) => [{ block: text, runs: first!.runs }, ...rest])
  }
  let count = 0
  const all = [...made, ...more.flat()].map(l => isTop(l) ? { block: number(++count), runs: l.runs } : l)
  // Straight after someone's own list it would become part of it.
  const apart = !old.length && from > 0 && isItem(lines[from - 1]!), isLast = to === lines.length
  lines.splice(from, to - from, ...(apart ? [empty()] : []), ...all, ...(orphans.length && all.length ? [empty()] : []), ...orphans)
  if (!all.length && !orphans.length && isLast) while (isEmpty(lines.at(-1))) lines.pop()
  return { draft: lines.every(isEmpty) ? '' : markdownOf(lines), at: all.length ? from + (apart ? 1 : 0) : undefined }
}

/** As it's sent. A list nobody wrote in says nothing, because the numbers are on the picture. */
export function sent(draft: string, at?: number): string {
  if (at === undefined) return draft
  const lines = linesOf(draft), end = find(lines, at)
  if (end === undefined || !lines.slice(at, end).every(blank)) return draft
  lines.splice(at, end - at)
  while (isEmpty(lines.at(-1))) lines.pop()
  return markdownOf(lines)
}

/** Where to go on writing: the first number with nothing beside it. */
export function goOn(draft: string, at?: number): number | undefined {
  if (at === undefined) return
  const lines = linesOf(draft), end = find(lines, at), i = lines.findIndex((l, i) => end !== undefined && i >= at && i < end && l.block.kind === 'number' && blank(l))
  return i < 0 ? undefined : i
}

/** Where the list begins after someone wrote in the message. Nothing once its first line has gone, or when that isn't sure. */
export function after(at: number, old = '', now = ''): number | undefined {
  if (!old || !now) return
  // Both count as far as they can, so a line can be the same from the start and from the end.
  const a = linesOf(old), b = linesOf(now), start = alike(a, b)[0], end = alike(a.toReversed(), b.toReversed())[0], rest = Math.min(end, Math.min(a.length, b.length) - start)
  const isBefore = at < start, isAfter = at >= a.length - end
  let next: number
  if (isBefore && isAfter && a.length !== b.length) return
  if (isBefore) next = at
  else if (isAfter) next = at + b.length - a.length
  // Written in its first item, and nowhere else.
  else if (at === start && a.length - rest === start + 1 && b.length - rest > start) next = at
  else return
  return find(b, next) === undefined ? undefined : next
}

/** Where the list that begins on this line ends. */
function find(lines: Line[], at: number): number | undefined {
  const isFirst = (l?: Line) => !!l && sameBlock(l.block, number(1))
  if (!isFirst(lines[at])) return
  let end = at + 1
  // A bullet that isn't indented starts a list of its own.
  while (end < lines.length && isItem(lines[end]!) && !isFirst(lines[end]) && !(lines[end]!.block.kind === 'bullet' && (lines[end]!.block as { depth: number }).depth === 0)) end++
  return end
}
function items(list: Line[]): Line[][] {
  const out: Line[][] = []
  for (const l of list) if (isTop(l) || !out.length) out.push([l]); else out.at(-1)!.push(l)
  return out
}
