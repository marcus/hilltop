// What someone drew on a picture, and what each mark looks like. The same as Markup.swift, MarkShape.swift and Grip.swift. The screen
// and the file that is sent both draw these parts. Everything is in the picture's own pixels, the right way up, from its top left corner.

/** Across and down. Marks are saved like this too. */
export type Point = [x: number, y: number]
export interface Rect { x: number; y: number; w: number; h: number }
export interface Size { w: number; h: number }

export const tools = ['pen', 'arrow', 'shape', 'text', 'number', 'hide', 'crop'] as const
export type Tool = typeof tools[number]
export const colors = ['red', 'yellow', 'green', 'blue', 'black', 'white'] as const
export type Color = typeof colors[number]
/** The same in light and dark, because the picture that is sent has only one look. */
export const inkOf: Record<Color, string> = { red: '#e5322d', yellow: '#ffc81f', green: '#1e8e4a', blue: '#1b6fe0', black: '#15191f', white: '#ffffff' }
/** Around a mark and for words on it, so that it can be read on any picture. */
export const edgeOf = (c: Color) => c === 'yellow' || c === 'white' ? '#15191f' : '#ffffff'
export const widths = ['Thin', 'Medium', 'Thick'] as const
export type Width = 0 | 1 | 2
export const lineOf = (w: Width) => [3, 5, 9][w]!, textSize = (w: Width) => [17, 23, 34][w]!, numberSize = (w: Width) => [12, 16, 23][w]!
export const titled = (s: string) => s[0]!.toUpperCase() + s.slice(1)

const kinds = ['pen', 'line', 'arrow', 'box', 'oval', 'text', 'number', 'hide'] as const
export type Kind = typeof kinds[number]
/** Saved with a draft, by the Mac and iPhone apps too, and read back by later versions. So anything added is optional, and names stay. */
export interface Mark {
  id: string; kind: Kind; color: Color; width: Width
  /** Pixels to one step of width. It comes from the size of the picture, so a mark looks the same on a small screenshot and a large photo. */
  unit: number
  /** Pen: the way it went. Line and arrow: both ends. Box, oval and hide: two opposite corners. Text: its top left. Number: its middle. */
  points: Point[]
  /** How hard a pen pressed at each point, from 0 to 1. */
  pressure?: number[]
  /** How far the middle of a line or arrow is pulled, as parts of its length: along it, and across. */
  bend?: Point
  text?: string
}
export interface Markup { marks: Mark[]; crop?: Rect }

const isNumber = (n: unknown): n is number => typeof n === 'number' && Number.isFinite(n), isPoint = (p: unknown): p is Point => Array.isArray(p) && p.length === 2 && p.every(isNumber)
/** Throws at anything it doesn't know, because that may be what hides something. */
export function readMarkup(saved: string): Markup {
  const all = JSON.parse(saved) as { marks: Mark[]; crop?: [Point, Point] | null }
  for (const m of all.marks) {
    const many = m.kind === 'pen' ? m.points.length > 0 : m.points.length === (m.kind === 'text' || m.kind === 'number' ? 1 : 2)
    if (!kinds.includes(m.kind) || !colors.includes(m.color) || ![0, 1, 2].includes(m.width) || !isNumber(m.unit) || !m.points.every(isPoint) || !many || typeof m.id !== 'string') throw new Error('a mark this can’t draw')
    if (m.bend && !isPoint(m.bend) || m.pressure && !m.pressure.every(isNumber)) throw new Error('a mark this can’t draw')
  }
  if (!all.crop) return { marks: all.marks }
  const [[x, y], [w, h]] = all.crop
  if (![x, y, w, h].every(isNumber)) throw new Error('a crop this can’t read')
  return { marks: all.marks, crop: { x, y, w, h } }
}
export const written = ({ marks, crop }: Markup) => JSON.stringify({ ...(crop && { crop: [[crop.x, crop.y], [crop.w, crop.h]] }), marks })
export const sameMarkup = (a: Markup, b: Markup) => a === b || a.marks.length === b.marks.length && a.marks.every((m, i) => m === b.marks[i] || JSON.stringify(m) === JSON.stringify(b.marks[i])) && (a.crop && b.crop ? sameRect(a.crop, b.crop) : a.crop === b.crop)
export const isPlain = (m: Markup) => !m.marks.length && !m.crop
/** The part that is kept. */
export const areaOf = (m: Markup, size: Size): Rect => m.crop ?? { x: 0, y: 0, ...size }
/** Numbered marks in order. What they say comes from their place here, so taking one away leaves no gap. */
export const numbersOf = (marks: Mark[]) => marks.filter(m => m.kind === 'number').map(m => m.id)
/** About one point on screen when the whole picture shows in a window of a usual size. */
export const unitFor = ({ w, h }: Size) => Math.max(Math.min(1, Math.min(w, h) / 120), Math.sqrt(w * h / 576_000))

// MARK: Points and areas

export const far = (a: Point, b: Point) => Math.hypot(b[0] - a[0], b[1] - a[1])
export const toward = (a: Point, b: Point, t: number): Point => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]
export const moved = (p: Point, dx: number, dy: number): Point => [p[0] + dx, p[1] + dy]
/** The end of a line from here that is level, upright or halfway between. */
export function level(a: Point, b: Point): Point { const turn = Math.round(Math.atan2(b[1] - a[1], b[0] - a[0]) / (Math.PI / 4)) * Math.PI / 4, long = far(a, b); return moved(a, Math.cos(turn) * long, Math.sin(turn) * long) }
/** The far corner of a square from here. */
export function square(a: Point, b: Point): Point { const side = Math.max(Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1])); return moved(a, b[0] < a[0] ? -side : side, b[1] < a[1] ? -side : side) }
/** How far along a line this is, and how far beside it, as parts of its length. */
export function offset(p: Point, a: Point, b: Point): Point { const dx = b[0] - a[0], dy = b[1] - a[1], long = Math.max(dx * dx + dy * dy, 1e-9), px = p[0] - a[0], py = p[1] - a[1]; return [(px * dx + py * dy) / long, (py * dx - px * dy) / long] }
export const lengthOf = (p: Point[]) => p.reduce((n, q, i) => i ? n + far(p[i - 1]!, q) : 0, 0)
export function around(p: Point[]): Rect {
  let [l, t] = p[0]!, r = l, b = t
  for (const [x, y] of p) { l = Math.min(l, x); r = Math.max(r, x); t = Math.min(t, y); b = Math.max(b, y) }
  return { x: l, y: t, w: r - l, h: b - t }
}
export const middle = (r: Rect): Point => [r.x + r.w / 2, r.y + r.h / 2]
export const holding = (r: Rect, p: Point): Point => [Math.min(Math.max(p[0], r.x), r.x + r.w), Math.min(Math.max(p[1], r.y), r.y + r.h)]
export const has = (r: Rect, p: Point, more = 0) => p[0] >= r.x - more && p[0] <= r.x + r.w + more && p[1] >= r.y - more && p[1] <= r.y + r.h + more
export const sameRect = (a: Rect, b: Rect) => a.x === b.x && a.y === b.y && a.w === b.w && a.h === b.h
/** On whole pixels, up to the last one it touches. */
export function whole(r: Rect): Rect { const x = Math.floor(r.x), y = Math.floor(r.y); return { x, y, w: Math.ceil(r.x + r.w) - x, h: Math.ceil(r.y + r.h) - y } }
export function overlap(a: Rect, b: Rect): Rect { const x = Math.max(a.x, b.x), y = Math.max(a.y, b.y); return { x, y, w: Math.max(Math.min(a.x + a.w, b.x + b.w) - x, 0), h: Math.max(Math.min(a.y + a.h, b.y + b.h) - y, 0) } }

// MARK: Words

/** How wide letters are, and where they break, which only a page knows. Everything is for letters 1 high. */
export interface Fonts {
  width(words: string, round: boolean): number
  /** Broken where it would be while it's typed, in a box this many letters wide. */
  broken(words: string, room: number): string[]
  up: number; down: number
  /** How tall a numeral is. */
  tall: number
}
let fonts: Fonts = { width: s => s.length * 0.55, broken: s => s.split('\n'), up: 0.95, down: 0.25, tall: 0.72 }
export const useFonts = (f: Fonts) => { fonts = f; letterings = new WeakMap() }
/** Where words wrap, and from one line to the next, for letters 1 high. */
export const wordRoom = 14, wordStep = 1.22

export interface Lettering { size: number; box: Rect; inner: Rect; lines: string[] }
let letterings = new WeakMap<Mark, Lettering>()
/** The words of a text mark, on a label in its color. */
export function lettering(m: Mark): Lettering {
  const known = letterings.get(m)
  if (known) return known
  const size = textSize(m.width) * m.unit, dx = size * 0.46, dy = size * 0.24, lines = fonts.broken(m.text ?? '', wordRoom), [x, y] = m.points[0]!
  const wide = Math.max(...lines.map(l => fonts.width(l.trimEnd(), false) * size), size * 0.3)
  const made = { size, lines, box: { x, y, w: wide + 2 * dx, h: lines.length * wordStep * size + 2 * dy }, inner: { x: x + dx, y: y + dy, w: wide, h: lines.length * wordStep * size } }
  letterings.set(m, made)
  return made
}

// MARK: What a mark looks like

export interface Part {
  /** A path, as SVG and canvas both take it. */
  d: string; color: string
  /** How wide the line along it is, or 0. */
  line: number; filled: boolean
  /** Letters, from this point on their line. */
  words?: { text: string; at: Point; size: number; round: boolean }
  /** Stays the same while the mark grows. */
  key: string
}
const hidden = '#101418'
const n = (v: number) => String(Math.round(v * 100) / 100), at = (p: Point) => n(p[0]) + ' ' + n(p[1])
const ellipse = (r: Rect) => { const rx = n(r.w / 2), ry = n(r.h / 2), y = n(r.y + r.h / 2); return `M${n(r.x)} ${y}A${rx} ${ry} 0 1 1 ${n(r.x + r.w)} ${y}A${rx} ${ry} 0 1 1 ${n(r.x)} ${y}Z` }
const box = ({ x, y, w, h }: Rect, c = 0) => c < 0.01 ? `M${n(x)} ${n(y)}H${n(x + w)}V${n(y + h)}H${n(x)}Z`
  : `M${n(x + c)} ${n(y)}H${n(x + w - c)}A${n(c)} ${n(c)} 0 0 1 ${n(x + w)} ${n(y + c)}V${n(y + h - c)}A${n(c)} ${n(c)} 0 0 1 ${n(x + w - c)} ${n(y + h)}H${n(x + c)}A${n(c)} ${n(c)} 0 0 1 ${n(x)} ${n(y + h - c)}V${n(y + c)}A${n(c)} ${n(c)} 0 0 1 ${n(x + c)} ${n(y)}Z`
export const pathOf = (p: Point[]) => 'M' + p.map(at).join('L')

/** The light or dark line that keeps a mark readable on any picture. */
const edge = (m: Mark) => m.unit * (m.kind === 'number' ? 1.6 : 1.2)
/** `label` is what a number says. A label can be without its words, while they are being written. */
export function partsOf(m: Mark, label = 1, words = true): Part[] {
  const all = [...inks(m, 'edge', edgeOf(m.color), edge(m)), ...inks(m, 'ink', m.kind === 'hide' ? hidden : inkOf[m.color])], put = (text: string, at: Point, size: number, round: boolean) => all.push({ d: '', key: `words${all.length}`, color: edgeOf(m.color), line: 0, filled: true, words: { text, at, size, round } })
  if (m.kind === 'number') {
    const text = String(label), size = numberSize(m.width) * m.unit * (label > 99 ? 0.8 : label > 9 ? 1.05 : 1.3), [x, y] = m.points[0]!
    put(text, [x - fonts.width(text, true) * size / 2, y + fonts.tall * size / 2], size, true)
  } else if (m.kind === 'text' && words) {
    const { lines, inner, size } = lettering(m), rise = (wordStep - fonts.up - fonts.down) / 2 + fonts.up
    for (const [i, line] of lines.entries()) if (line.trim()) put(line.trimEnd(), [inner.x, inner.y + (i * wordStep + rise) * size], size, false)
  }
  return all
}
/** Around a chosen mark. */
export const halo = (m: Mark, color: string, wide: number) => inks(m, 'halo', color, edge(m) + wide)

/** The colored part, or something larger behind it. */
function inks(m: Mark, name: string, color: string, grown = 0): Part[] {
  const line = lineOf(m.width) * m.unit, part = (d: string, line: number, filled = false, i = 0): Part => ({ d, key: name + i, color, line, filled })
  switch (m.kind) {
    case 'pen': return m.pressure?.length === m.points.length ? pressed(m.points, m.pressure, line, grown).map((d, i) => part(d, 0, true, i)) : smooth(m.points).map((d, i) => part(d, line + 2 * grown, false, i))
    case 'line': return [part(shaft(m, 1), line + 2 * grown)]
    case 'arrow': { const { d, joint, end } = head(m); return [part(shaft(m, end), line + 2 * grown), part(d, joint + 2 * grown, true, 1)] }
    case 'box': { const r = around(m.points); return [part(box(r, Math.min(line * 0.9, r.w / 2, r.h / 2)), line + 2 * grown)] }
    case 'oval': return [part(ellipse(around(m.points)), line + 2 * grown)]
    // Square corners on whole pixels, so that nothing under it shows through.
    case 'hide': return [part(box(whole(around(m.points))), 2 * grown, true)]
    case 'number': { const r = numberSize(m.width) * m.unit + grown, [x, y] = m.points[0]!; return [part(ellipse({ x: x - r, y: y - r, w: 2 * r, h: 2 * r }), 0, true)] }
    case 'text': { const l = lettering(m); return [part(box(l.box, l.size * 0.42), 2 * grown, true)] }
  }
}

/** Each leans on its neighbors, which takes out the shake of a hand and leaves the ends alone. */
export function calm(p: Point[]): Point[] {
  for (let turn = 0; turn < 2 && p.length > 2; turn++) p = p.map((b, i) => { const a = p[i - 1], c = p[i + 1]; return a && c ? [(a[0] + 2 * b[0] + c[0]) / 4, (a[1] + 2 * b[1] + c[1]) / 4] : b })
  return p
}
/** A drawing is cut into runs of this many steps. Only the last run changes under a hand, so only there is anything painted again. */
const run = 24
/** A curve through the middle of every step. */
function smooth(points: Point[]): string[] {
  const p = calm(points), out: string[] = []
  let d = 'M' + at(p[0]!)
  for (let i = 1; i < p.length - 1; i++) {
    const to = at(toward(p[i]!, p[i + 1]!, 0.5))
    d += `Q${at(p[i]!)} ${to}`
    if (i % run === 0) { out.push(d); d = 'M' + to }
  }
  return [...out, d + 'L' + at(p.at(-1)!)]
}
/** Wider where a pen pressed harder: a round end at every step, and the skin between each two. One long outline that crosses itself this often would be slow to fill. */
function pressed(points: Point[], pressure: number[], line: number, grown: number): string[] {
  const p = calm(points), radius = calm(pressure.map(v => [v, 0])).map(([v]) => line / 2 * (0.55 + 1.35 * Math.max(v, 0) ** 0.8) + grown), out: string[] = []
  for (let first = 0; first < Math.max(p.length - 1, 1); first += run) {
    let d = ''
    for (let i = first; i <= Math.min(first + run, p.length - 1); i++) {
      const b = p[i]!, s = radius[i]!, a = p[i - 1], r = radius[i - 1]!
      d += ellipse({ x: b[0] - s, y: b[1] - s, w: 2 * s, h: 2 * s })
      if (i === first || !a || a[0] === b[0] && a[1] === b[1]) continue
      const long = far(a, b), nx = (b[1] - a[1]) / long, ny = (a[0] - b[0]) / long
      // The same way around as the circles, so that overlaps add up and leave no holes.
      d += pathOf([moved(a, -nx * r, -ny * r), moved(a, nx * r, ny * r), moved(b, nx * s, ny * s), moved(b, -nx * s, -ny * s)]) + 'Z'
    }
    out.push(d)
  }
  return out
}

/** The point a bent line leans toward, twice as far out as its middle. */
function pull(m: Mark): Point {
  const [a, b] = m.points as [Point, Point], bend = m.bend ?? [0, 0], dx = b[0] - a[0], dy = b[1] - a[1]
  return moved(toward(a, b, 0.5), 2 * (bend[0] * dx - bend[1] * dy), 2 * (bend[0] * dy + bend[1] * dx))
}
/** Where a line or arrow is, from 0 at its start to 1 at its end. */
export function along(m: Mark, t: number): Point { const [a, b] = m.points as [Point, Point], c = pull(m); return toward(toward(a, c, t), toward(c, b, t), t) }
const shaft = (m: Mark, t: number) => m.bend ? `M${at(m.points[0]!)}Q${at(toward(m.points[0]!, pull(m), t))} ${at(along(m, t))}` : pathOf([m.points[0]!, along(m, t)])
/** The head follows the last part of the bend. The shaft stops inside it. */
function head(m: Mark): { d: string; joint: number; end: number } {
  const line = lineOf(m.width) * m.unit, tip = m.points[1]!, steps = Array.from({ length: 65 }, (_, i) => 1 - i / 64), way = steps.map(t => along(m, t))
  const size = Math.min(3.3 * line + 5 * m.unit, 0.6 * lengthOf(way)), joint = Math.min(0.7 * line, size * 0.3), back = way.find(p => far(p, tip) >= size) ?? m.points[0]!
  const turn = Math.atan2(tip[1] - back[1], tip[0] - back[0]), spot = (x: number, y: number) => moved(tip, Math.cos(turn) * x - Math.sin(turn) * y, Math.sin(turn) * x + Math.cos(turn) * y), half = 0.52 * size - joint / 2
  return { d: pathOf([spot(-joint / 2, 0), spot(-size, half), spot(-size * 0.8, 0), spot(-size, -half)]) + 'Z', joint, end: steps[way.findIndex(p => far(p, tip) >= size * 0.62)] ?? 0 }
}

// MARK: Finding marks

export function boundsOf(m: Mark): Rect {
  if (m.kind === 'text') return lettering(m).box
  if (m.kind === 'number') { const r = numberSize(m.width) * m.unit, [x, y] = m.points[0]!; return { x: x - r, y: y - r, w: 2 * r, h: 2 * r } }
  return around(m.kind === 'line' || m.kind === 'arrow' ? wayOf(m) : m.points)
}
/** All it covers, edge and head too. */
export function reachOf(m: Mark): Rect { const r = boundsOf(m), more = (lineOf(m.width) * 2.6 + 4) * m.unit; return { x: r.x - more, y: r.y - more, w: r.w + 2 * more, h: r.h + 2 * more } }
/** The topmost mark under a press. What is chosen goes first, and its inside counts. */
export function hit(marks: Mark[], p: Point, reach: number, chosen?: string): string | undefined {
  const m = marks.find(m => m.id === chosen)
  if (m && (isOn(m, p, reach) || (m.kind === 'box' || m.kind === 'oval') && has(boundsOf(m), p))) return m.id
  return marks.findLast(m => isOn(m, p, reach))?.id
}
function isOn(m: Mark, p: Point, reach: number): boolean {
  const box = boundsOf(m)
  if (m.kind === 'hide' || m.kind === 'text') return has(box, p, reach / 2)
  if (m.kind === 'number') return far(middle(box), p) <= box.w / 2 + reach / 2
  const near = reach + lineOf(m.width) * m.unit / 2
  if (!has(box, p, near)) return false
  const way = wayOf(m)
  return way.some((b, i) => { const a = way[i - 1] ?? b; return (i > 0 || way.length === 1) && far(toward(a, b, Math.min(Math.max(offset(p, a, b)[0], 0), 1)), p) <= near })
}
/** Its line, as points. */
export function wayOf(m: Mark): Point[] {
  if (m.kind === 'line' || m.kind === 'arrow') return m.bend ? Array.from({ length: 25 }, (_, i) => along(m, i / 24)) : m.points
  if (m.kind === 'box') { const c = gripsAround(around(m.points)).map(g => g.at); return [...c, c[0]!] }
  if (m.kind === 'oval') { const r = around(m.points), [x, y] = middle(r); return Array.from({ length: 49 }, (_, i) => [x + Math.cos(i / 24 * Math.PI) * r.w / 2, y + Math.sin(i / 24 * Math.PI) * r.h / 2]) }
  return m.points
}

// MARK: Grips

/** A place on a mark, or on the edge of a crop, that can be pulled. Corners go around from the top left, and so do sides from the top. */
export interface Grip { kind: 'start' | 'end' | 'bend' | 'corner' | 'side'; i: number; at: Point }
/** Points across. */
export const gripSize = 10

/** The end of an arrow is held a little `beyond` its tip, so the head can be seen. */
export function gripsOf(m: Mark, beyond: number): Grip[] {
  if (m.kind === 'line' || m.kind === 'arrow') {
    // The middle comes last, so that both ends of a short one win.
    const tip = m.points[1]!, from = along(m, 0.9), out = m.kind === 'arrow' ? beyond / Math.max(far(from, tip), 1e-6) : 0
    return [{ kind: 'start', i: 0, at: m.points[0]! }, { kind: 'end', i: 0, at: toward(from, tip, 1 + out) }, { kind: 'bend', i: 0, at: along(m, 0.5) }]
  }
  return m.kind === 'box' || m.kind === 'oval' || m.kind === 'hide' ? gripsAround(around(m.points)) : []
}
export function gripsAround({ x, y, w, h }: Rect, edges = false): Grip[] {
  const c: Point[] = [[x, y], [x + w, y], [x + w, y + h], [x, y + h]]
  return [...c.map((at, i): Grip => ({ kind: 'corner', i, at })), ...(edges ? c.map((p, i): Grip => ({ kind: 'side', i, at: toward(p, c[(i + 1) % 4]!, 0.5) })) : [])]
}
export function nearest(p: Point, all: Grip[], within: number): Grip | undefined {
  let best: Grip | undefined
  for (const g of all) if (far(g.at, p) <= within && (!best || far(g.at, p) < far(best.at, p))) best = g
  return best
}
export function shaped(g: Grip, m: Mark, p: Point, straight: boolean): Mark {
  const [a, b] = m.points as [Point, Point]
  if (g.kind === 'start') return { ...m, points: [straight ? level(b, p) : p, b] }
  if (g.kind === 'end') return { ...m, points: [a, straight ? level(a, p) : p] }
  if (g.kind === 'corner') { const far = gripsAround(around(m.points))[(g.i + 2) % 4]!.at; return { ...m, points: [far, straight ? square(far, p) : p] } }
  if (g.kind !== 'bend') return m
  const { bend: _, ...rest } = m, [x, y] = offset(p, a, b)
  // Close to straight is straight.
  return Math.abs(y) < 0.035 ? rest : { ...rest, bend: [Math.min(Math.max(x - 0.5, -0.4), 0.4), Math.min(Math.max(y, -1.5), 1.5)] }
}
export function edgesOf(g: Grip, r: Rect, p: Point, least: number): Rect {
  let l = r.x, t = r.y, e = r.x + r.w, b = r.y + r.h
  const side = g.kind === 'side'
  if (side ? g.i === 3 : g.i === 0 || g.i === 3) l = Math.min(p[0], e - least)
  if (side ? g.i === 1 : g.i === 1 || g.i === 2) e = Math.max(p[0], l + least)
  if (side ? g.i === 0 : g.i < 2) t = Math.min(p[1], b - least)
  if (side ? g.i === 2 : g.i > 1) b = Math.max(p[1], t + least)
  return { x: l, y: t, w: e - l, h: b - t }
}
