import { around, far, lengthOf, middle, offset, toward, type Kind, type Mark, type Point, type Rect } from './marks.ts'

/** Finds the clean shape in a rough one. Only when it is sure, because the drawing is what someone meant until then. The same as ShapeGuess.swift. */
export function clean(drawn: Mark): Mark | undefined {
  if (drawn.kind !== 'pen') return
  const p = evenly(drawn.points, 96)
  if (p.length <= 8) return
  const box = around(p), size = Math.hypot(box.w, box.h), length = lengthOf(p), { pressure: _, ...made } = drawn
  if (size <= 16 * drawn.unit) return
  const l = line(p, length)
  if (l) return { ...made, kind: 'line', points: l }
  const a = arrow(p)
  if (a) return { ...made, kind: 'arrow', ...a }
  const r = round(p, box, size, length)
  if (r) return { ...made, kind: r[0], points: [[r[1].x, r[1].y], [r[1].x + r[1].w, r[1].y + r[1].h]] }
}

function line(p: Point[], length: number): [Point, Point] | undefined {
  const a = p[0]!, b = p.at(-1)!
  if (far(a, b) > 0.95 * length && p.every(q => Math.abs(offset(q, a, b)[1]) < 0.05)) return [a, level(a, b)]
}
/** Almost level or upright is meant to be. */
function level(a: Point, b: Point): Point {
  const dx = Math.abs(b[0] - a[0]), dy = Math.abs(b[1] - a[1])
  return dy < 0.06 * dx ? [b[0], a[1]] : dx < 0.06 * dy ? [a[0], b[1]] : b
}

/** A shaft that ends in a head, in one go: out to the tip, then back on both sides of it. */
function arrow(p: Point[]): { points: [Point, Point]; bend?: Point } | undefined {
  const a = p[0]!, t = tip(p), b = p[t]!, shaft = p.slice(0, t + 1), head = p.slice(t).map(q => offset(q, a, b))
  if (shaft.length <= Math.trunc(p.length / 4) || head.length <= 4) return
  // Behind the tip, on both sides, and close to it.
  if (!head.every(([x, y]) => x > 0.45 && x < 1.03 && Math.abs(y) < 0.5) || !head.some(([x, y]) => y > 0.05 && x < 0.96) || !head.some(([x, y]) => y < -0.05 && x < 0.96)) return
  const out = shaft.map(q => offset(q, a, b))
  if (out.some((q, i) => i && q[0] - out[i - 1]![0] <= -0.02)) return
  const pull = out.reduce((m, q) => Math.abs(q[0] - 0.5) < Math.abs(m[0] - 0.5) ? q : m)[1]
  // Straight, or one smooth bow.
  if (Math.abs(pull) >= 0.4 || !out.every(([x, y]) => Math.abs(y - 4 * pull * x * (1 - x)) < 0.06)) return
  return Math.abs(pull) < 0.05 ? { points: [a, level(a, b)] } : { points: [a, b], bend: [0, pull] }
}
/** The first time it is as far out as it gets. Drawing a head often comes back to the same place. */
export function tip(p: Point[]): number {
  const out = p.map(q => far(p[0]!, q)), most = Math.max(...out)
  let i = Math.max(out.findIndex(d => d >= 0.95 * most), 0)
  while (i + 1 < out.length && out[i + 1]! > out[i]!) i++
  return i
}

function round(p: Point[], box: Rect, size: number, length: number): [Kind, Rect] | undefined {
  const about = 2 * (box.w + box.h), m = middle(box)
  if (far(p[0]!, p.at(-1)!) >= 0.22 * size || Math.min(box.w, box.h) <= 0.12 * size || length <= 0.72 * about || length >= 1.18 * about) return
  // Once around, and not a figure of eight.
  let turn = 0, last = Math.atan2(p[0]![1] - m[1], p[0]![0] - m[0])
  for (const q of p) { const now = Math.atan2(q[1] - m[1], q[0] - m[0]), by = now - last; turn += by - 2 * Math.PI * Math.round(by / (2 * Math.PI)); last = now }
  if (Math.abs(Math.abs(turn) - 2 * Math.PI) >= 0.9) return
  const oval = { sum: 0, most: 0 }, square = { sum: 0, most: 0 }
  for (const q of p) {
    const x = Math.abs(q[0] - m[0]) * 2 / box.w, y = Math.abs(q[1] - m[1]) * 2 / box.h, o = Math.abs(Math.hypot(x, y) - 1), s = Math.abs(Math.max(x, y) - 1)
    oval.sum += o; oval.most = Math.max(oval.most, o); square.sum += s; square.most = Math.max(square.most, s)
  }
  const best = oval.sum < square.sum ? oval : square
  if (best.sum / p.length >= 0.1 || best.most >= 0.32) return
  const side = (box.w + box.h) / 2
  return [best === oval ? 'oval' : 'box', Math.abs(box.w - box.h) < 0.14 * Math.max(box.w, box.h) ? { x: m[0] - side / 2, y: m[1] - side / 2, w: side, h: side } : box]
}

/** The same way in `count` equal steps. */
export function evenly(points: Point[], count: number): Point[] {
  const length = lengthOf(points)
  if (points.length < 2) return points
  if (!length) return [points[0]!]
  const step = length / (count - 1), made = [points[0]!]
  let left = step
  for (const [i, b] of points.entries()) {
    const a = points[i - 1]
    if (!a) continue
    const d = far(a, b)
    let at = left
    while (at <= d && d > 0) { made.push(toward(a, b, at / d)); at += step }
    left = at - d
  }
  if (made.length < count) made.push(points.at(-1)!)
  return made
}
