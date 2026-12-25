import { areaOf, around, boundsOf, colors, edgesOf, far, gripsAround, gripsOf, has, hit, holding, lengthOf, level, middle, moved, nearest, numbersOf, overlap, sameMarkup, sameRect, shaped, square, textSize, titled, toward, unitFor, wayOf, whole, type Color, type Grip, type Kind, type Mark, type Markup, type Point, type Rect, type Size, type Tool, type Width } from './marks.ts'
import { clean } from './guess.ts'

export interface Touch {
  at: Point; pressure?: number
  /** Shift is down: level lines, true squares and circles. */
  straight?: boolean
}
type Hand =
  | { is: 'away' | 'spent' }
  /** Down, and not yet a tap or a stroke. */
  | { is: 'resting'; touch: Touch; on?: string }
  | { is: 'drawing'; from: Point; still: Point }
  | { is: 'moving'; mark: Mark; from: Point }
  | { is: 'shaping'; mark: Mark; grip: Grip; off: Point }
  | { is: 'snapped'; drawn: Mark; clean: Mark; from: Point }
  | { is: 'cropping'; was: Rect; grip?: Grip; from: Point }

const newID = () => crypto.randomUUID().toUpperCase()

/**
 * One picture being marked up. It holds the marks, the tool in hand and what can be undone, and knows what a press means. The same as
 * MarkupEditor.swift. It stores and sends nothing: whoever opened it is told when something changed.
 */
export class Marker {
  markup: Markup
  /** Pixels in the picture, which may be more than in the copy on screen. */
  readonly size: Size
  /** The first number to use. The next picture in the same message carries on. */
  first = 1
  tool: Tool = 'pen'
  /** What Shape draws. Choosing Shape again switches it. */
  shape: 'box' | 'oval' = 'box'
  chosen?: string
  /** A finger or pointer is making or moving something. */
  isDrawing = false
  /** Words are being written on this one, and every key belongs to them. */
  typing?: string
  live?: Mark
  liveCrop?: Rect
  /** From the tip of an arrow to its handle, in pixels. The screen knows how large a handle is. */
  beyond = 0
  /** The part that can be seen now, in pixels. */
  visible?: Rect
  redraw = () => {}
  /** A rough shape became a clean one. */
  snapped = (_drawn: Mark, _clean: Mark) => {}

  #past: Markup[] = []
  #future: Markup[] = []
  #color: Color = 'red'
  #width: Width = 1
  #before: Tool = 'pen'
  /** Several small nudges are one thing to undo. */
  #nudged?: string
  #hand: Hand = { is: 'away' }
  #stillness?: ReturnType<typeof setTimeout>
  #reach = 8
  /** Pressed while it was already chosen, so letting go without moving means something more. */
  #tapped?: string

  constructor(size: Size, markup: Markup = { marks: [] }) { this.size = size; this.markup = markup }

  // MARK: What shows

  get area() { return areaOf(this.markup, this.size) }
  get #all(): Rect { return { x: 0, y: 0, ...this.size } }
  /** Crop shows all of the picture, and the other tools what is kept of it. */
  get shown() { return this.tool === 'crop' ? this.#all : this.area }
  get crop() { return this.liveCrop ?? this.area }
  get unit() { return unitFor(this.area) }
  get numbers() { return numbersOf(this.markup.marks) }
  get isShaping() { return this.#hand.is === 'shaping' }
  /** The marks as they are this moment, with the one in hand. */
  get current(): Mark[] {
    const { live } = this, all = this.markup.marks
    return !live ? all : all.some(m => m.id === live.id) ? all.map(m => m.id === live.id ? live : m) : [...all, live]
  }
  /** Where the mark that is changing, or chosen, is among them. It is painted apart from the others. */
  get inHand() { const id = this.live?.id ?? this.chosen; return id ? this.current.findIndex(m => m.id === id) : -1 }
  mark(id?: string) { return id ? this.current.find(m => m.id === id) : undefined }
  /** With the words that are still being written. */
  get soFar(): Markup { return this.typing ? { ...this.markup, marks: this.current.filter(m => m.kind !== 'text' || m.text?.trim()) } : this.markup }

  // MARK: The bar

  pick(next: Tool) {
    this.cancel(); this.finishTyping()
    if (next === 'shape' && this.tool === 'shape') {
      const m = this.mark(this.chosen), held = m?.kind === 'box' || m?.kind === 'oval' ? m : undefined
      this.shape = (held?.kind ?? this.shape) === 'box' ? 'oval' : 'box'
      if (held) this.#put({ ...held, kind: this.shape })
    } else if (next !== this.tool) this.chosen = undefined
    if (next === 'crop' && this.tool !== 'crop') this.#before = this.tool
    this.tool = next
    this.redraw()
  }
  get color() { return this.#color }
  set color(color: Color) { this.#color = color; this.#change({ color }) }
  get width() { return this.#width }
  set width(width: Width) { this.#width = width; this.#change({ width }) }
  #change(to: Partial<Mark>) { const m = this.mark(this.chosen); if (m && m.kind !== 'hide') this.#put({ ...m, ...to }); this.redraw() }

  // MARK: Undo

  get canUndo() { return this.#past.length > 0 }
  get canRedo() { return this.#future.length > 0 }
  undo() {
    this.cancel(); this.finishTyping()
    const last = this.#past.pop()
    if (last) { this.#future.push(this.markup); this.#show(last) }
  }
  redo() {
    this.cancel(); this.finishTyping()
    const next = this.#future.pop()
    if (next) { this.#past.push(this.markup); this.#show(next) }
  }
  #show(next: Markup) {
    this.markup = next; this.#nudged = undefined
    // A drawing isn't held, so the pen can go on over it.
    if ((this.mark(this.chosen)?.kind ?? 'pen') === 'pen') this.chosen = undefined; else this.#follow()
    this.redraw()
  }
  /** False when there was nothing to change, and then there is nothing to undo either. */
  #edit(next: Markup): boolean {
    if (sameMarkup(next, this.markup)) return false
    this.#past.push(this.markup); this.#future = []; this.markup = next; this.#nudged = undefined
    return true
  }
  #with(m: Mark): Markup { const all = this.markup.marks; return { ...this.markup, marks: all.some(o => o.id === m.id) ? all.map(o => o.id === m.id ? m : o) : [...all, m] } }
  #without(id: string): Markup { return { ...this.markup, marks: this.markup.marks.filter(m => m.id !== id) } }
  /** Changes a mark, or adds a new one. */
  #put(m: Mark) {
    // A mark being written on changes with its words.
    if (this.live?.id === m.id) this.live = m; else this.#edit(this.#with(m))
    this.redraw()
  }

  // MARK: The chosen mark

  choose(id?: string) { if (id !== this.chosen) { this.chosen = id; this.#follow(); this.redraw() } }
  /** The bar shows what the chosen mark has. */
  #follow() { const m = this.mark(this.chosen); if (m && m.kind !== 'hide') { this.#color = m.color; this.#width = m.width } }
  chooseNext(by: 1 | -1) {
    this.finishTyping()
    const all = this.markup.marks, n = all.length, at = all.findIndex(m => m.id === this.chosen)
    if (n) this.choose(all[((at < 0 && by < 0 ? 0 : at) + by + n) % n]!.id)
  }
  delete(id = this.chosen) {
    if (!id) return
    this.cancel()
    if (this.typing === id) { this.typing = undefined; this.live = undefined }
    if (this.chosen === id) this.chosen = undefined
    this.#edit(this.#without(id))
    this.redraw()
  }
  /** In steps of about a point on screen. With Crop, it moves the part that is kept. */
  nudge(dx: number, dy: number) {
    this.cancel()
    const kept = this.markup.crop, m = this.mark(this.chosen), step = (d: number) => Math.sign(d) * Math.ceil(Math.abs(d * this.unit))
    if (this.tool === 'crop') { if (kept) this.#nudge('crop', { ...this.markup, crop: this.#slid(kept, step(dx), step(dy)) }) }
    else if (m && !this.typing) this.#nudge(m.id, this.#with(this.#moved(m, dx * m.unit, dy * m.unit)))
  }
  #nudge(what: string, next: Markup) {
    const again = this.#nudged === what
    // At the edge nothing moves, and no step was added.
    if (!this.#edit(next)) return
    if (again) this.#past.pop()
    this.#nudged = what
    this.redraw()
  }

  /** Puts a mark in the middle of what can be seen, for the keyboard. A pen needs a hand. */
  place(kind: Tool) {
    if (this.tool !== kind) this.pick(kind); else this.finishTyping()
    const room = overlap(this.visible ?? this.area, this.area), reach = Math.min(room.w, room.h) / 6, u = this.unit
    let at = middle(room)
    while (this.markup.marks.some(m => far(middle(boundsOf(m)), at) < 2 * u)) at = moved(at, 24 * u, 24 * u)
    if (kind === 'pen' || kind === 'crop') return
    if (kind === 'text') { this.#write(this.#new('text', [moved(at, 0, -0.85 * textSize(this.#width) * u)], '')); return }
    if (kind === 'arrow') this.#put(this.#new('arrow', [moved(at, -reach, reach), moved(at, reach, -reach)]))
    else if (kind === 'shape') this.#put(this.#new(this.shape, [moved(at, -reach, -reach), moved(at, reach, reach)]))
    else if (kind === 'hide') this.#put(this.#new('hide', [moved(at, -reach, -reach / 2), moved(at, reach, reach / 2)]))
    else this.#put(this.#new('number', [at]))
    this.chosen = this.markup.marks.at(-1)?.id
    this.redraw()
  }

  /** Esc, one step at a time. False when there is nothing left to let go of. */
  escape(): boolean {
    if (this.typing) this.finishTyping()
    else if (this.isDrawing) this.cancel()
    else if (this.tool === 'crop') this.pick(this.#before)
    else if (this.chosen) this.choose()
    else return false
    return true
  }
  /** Leaves nothing half done: ends the stroke in hand, keeps the words being typed, and goes from Crop back to the tool before it. */
  settle() { this.lift(); this.finishTyping(); if (this.tool === 'crop') this.pick(this.#before) }

  // MARK: Words

  #new(kind: Kind, points: Point[], text?: string): Mark { return { id: newID(), kind, color: this.#color, width: this.#width, unit: this.unit, points, ...(text !== undefined && { text }) } }
  #write(m: Mark) { this.live = m; this.chosen = m.id; this.#follow(); this.typing = m.id; this.redraw() }
  type(words: string) {
    if (!this.typing || !this.live) return
    let m: Mark = { ...this.live, text: words }
    // It grows to the left once it reaches the edge.
    const { w } = boundsOf(m), a = this.area, [x, y] = m.points[0]!
    const to = Math.max(Math.min(x, a.x + a.w - w - 4 * m.unit), Math.min(x, a.x + 4 * m.unit))
    if (to !== x) m = { ...m, points: [[to, y]] }
    this.live = m
    this.redraw()
  }
  /** Words that say nothing are taken away. */
  finishTyping() {
    const id = this.typing, m = this.live
    if (!id || !m) return
    this.typing = undefined; this.live = undefined
    if (m.text?.trim()) this.#put(m); else { this.chosen = undefined; this.#edit(this.#without(id)) }
    this.redraw()
  }
  editText(id: string) { const m = this.mark(id); if (m?.kind === 'text') { this.cancel(); this.finishTyping(); this.#write(m) } }

  // MARK: The hand

  /** `reach` is how close counts as on something. In pixels, as is everything here. */
  press(t: Touch, reach: number) {
    this.cancel()
    this.#reach = reach
    if (this.typing) { this.finishTyping(); this.#hand = { is: 'spent' }; return }
    if (this.tool === 'crop') { this.#hand = { is: 'cropping', was: this.crop, grip: nearest(t.at, gripsAround(this.crop, true), reach), from: t.at }; this.isDrawing = true; return }
    const held = this.mark(this.chosen), grip = held && nearest(t.at, gripsOf(held, this.beyond), reach)
    if (held && grip) {
      const at = grip.kind === 'end' ? held.points[1]! : grip.at
      this.#hand = { is: 'shaping', mark: held, grip, off: [at[0] - t.at[0], at[1] - t.at[1]] }; this.isDrawing = true
      return
    }
    if (!has(this.shown, t.at, reach)) { this.#hand = { is: 'spent' }; return }
    const on = hit(this.markup.marks, t.at, reach * 0.6, this.chosen), m = this.mark(on)
    if (m && (this.tool !== 'pen' || on === this.chosen)) {
      this.#hand = { is: 'moving', mark: m, from: t.at }; this.isDrawing = true
      if (on === this.chosen || this.tool === 'text' && m.kind === 'text') this.#tapped = on
      this.choose(on)
      return
    }
    this.isDrawing = true
    if (this.tool === 'number') {
      const made = this.#new('number', [holding(this.area, t.at)])
      this.live = made; this.chosen = made.id; this.#hand = { is: 'moving', mark: made, from: t.at }
      this.redraw()
    } else this.#hand = { is: 'resting', touch: t, on }
  }

  drag(touches: Touch[]) { for (const t of touches) this.#drag(t); if (touches.length) this.redraw() }
  #drag(t: Touch) {
    const slop = this.#reach * 0.3, hand = this.#hand, m = this.live
    switch (hand.is) {
      case 'resting': {
        const { at, pressure } = hand.touch
        if (far(at, t.at) <= slop) return
        this.chosen = undefined
        if (this.tool === 'pen') this.live = { ...this.#new('pen', [at]), ...(pressure !== undefined && { pressure: [pressure] }) }
        else if (this.tool === 'arrow' || this.tool === 'hide') this.live = this.#new(this.tool, [at, t.at])
        else if (this.tool === 'shape') this.live = this.#new(this.shape, [at, t.at])
        else return
        this.#hand = { is: 'drawing', from: at, still: at }
        this.#drag(t)
        return
      }
      case 'drawing': {
        if (!m) return
        if (m.kind !== 'pen') { this.live = { ...m, points: [hand.from, t.straight ? (m.kind === 'arrow' ? level : square)(hand.from, t.at) : t.at] }; return }
        if (far(m.points.at(-1)!, t.at) <= 0.6 * m.unit) return
        const { pressure, ...rest } = m
        this.live = { ...rest, points: [...m.points, t.at], ...(pressure && t.pressure !== undefined && { pressure: [...pressure, t.pressure] }) }
        if (far(hand.still, t.at) > slop) { this.#hand = { ...hand, still: t.at }; this.#waitForStillness() }
        return
      }
      case 'moving':
        if (m?.id !== hand.mark.id && far(hand.from, t.at) <= slop) return
        this.#tapped = undefined
        this.live = this.#moved(hand.mark, t.at[0] - hand.from[0], t.at[1] - hand.from[1])
        return
      case 'shaping': this.live = shaped(hand.grip, hand.mark, moved(t.at, ...hand.off), t.straight ?? false); return
      case 'snapped': if (m !== hand.clean || far(hand.from, t.at) > 2 * slop) this.live = this.#stretched(hand.clean, hand.from, t.at); return
      case 'cropping': this.#cropped(hand.was, hand.grip, hand.from, t)
    }
  }

  lift() {
    clearTimeout(this.#stillness)
    const was = this.#hand, made = this.live, crop = this.liveCrop, tapped = this.#tapped
    this.#hand = { is: 'away' }; this.isDrawing = false; this.liveCrop = undefined; this.#tapped = undefined
    if (was.is !== 'away' && !this.typing) this.live = undefined
    switch (was.is) {
      case 'resting':
        if (was.on) { this.chosen = was.on; this.#follow() }
        else if (this.tool === 'text') { const s = textSize(this.#width) * this.unit; this.#write(this.#new('text', [moved(was.touch.at, -0.46 * s, -0.85 * s)], '')) }
        else if (this.chosen) this.chosen = undefined
        else if (this.tool === 'pen') this.#put(this.#new('pen', [was.touch.at]))
        break
      case 'drawing':
        if (made?.kind === 'pen') this.#put(made)
        else if (made && far(made.points[0]!, made.points[1]!) > 8 * made.unit) { this.#put(made); this.chosen = made.id }
        break
      case 'moving':
        if (tapped && was.mark.kind === 'text') this.editText(tapped)
        else if (made) { this.#put(made); this.#follow() }
        break
      case 'shaping': if (made) this.#put(made); break
      // Two steps, so that undo gives back what was drawn.
      case 'snapped': if (made) { this.#put(was.drawn); this.#put(made); this.chosen = made.id } break
      case 'cropping': if (crop) { const kept = overlap(whole(crop), this.#all), { marks } = this.markup; this.#edit(sameRect(kept, this.#all) ? { marks } : { marks, crop: kept }) }
    }
    this.redraw()
  }

  /** The system took over. What is clearly a stroke by then is kept. */
  interrupt() {
    if ((this.#hand.is === 'drawing' || this.#hand.is === 'snapped') && this.live && lengthOf(wayOf(this.live)) > 2 * this.#reach) this.lift(); else this.cancel()
  }
  /** Takes back what is in hand. */
  cancel() {
    clearTimeout(this.#stillness)
    const hand = this.#hand
    if (hand.is === 'away') return
    if (hand.is === 'moving' && !this.markup.marks.some(m => m.id === hand.mark.id)) this.chosen = undefined
    this.#hand = { is: 'away' }; this.live = undefined; this.liveCrop = undefined; this.#tapped = undefined; this.isDrawing = false
    this.redraw()
  }

  #waitForStillness() { clearTimeout(this.#stillness); this.#stillness = setTimeout(() => this.heldStill(), 450) }
  /** The end of a stroke, held for a moment. A rough shape becomes a clean one, and stays in hand to be stretched. */
  heldStill() {
    const drawn = this.live, made = this.#hand.is === 'drawing' && drawn ? clean(drawn) : undefined
    if (!drawn || !made) return
    this.live = made; this.#hand = { is: 'snapped', drawn, clean: made, from: drawn.points.at(-1)! }
    this.snapped(drawn, made)
    this.redraw()
  }

  #stretched(m: Mark, from: Point, to: Point): Mark {
    const [a, b] = m.points as [Point, Point]
    // A pen that drew an arrow ends beside the tip, so it is the distance that counts.
    if (m.kind === 'line' || m.kind === 'arrow') return { ...m, points: [a, moved(b, to[0] - from[0], to[1] - from[1])] }
    const c = middle(around(m.points)), scale = Math.max(far(c, to) / Math.max(far(c, from), 1), 0.1)
    return { ...m, points: m.points.map(p => toward(c, p, scale)) }
  }
  /** Its middle stays on the part that is kept. */
  #moved(m: Mark, dx: number, dy: number): Mark {
    const at = middle(boundsOf(m)), to = holding(this.area, moved(at, dx, dy))
    return { ...m, points: m.points.map(p => moved(p, to[0] - at[0], to[1] - at[1])) }
  }

  // MARK: Crop

  /** On whole pixels, so that nothing is blurred and it keeps its size. */
  #slid(r: Rect, dx: number, dy: number): Rect { return { ...r, x: Math.min(Math.max(Math.round(r.x + dx), 0), this.size.w - r.w), y: Math.min(Math.max(Math.round(r.y + dy), 0), this.size.h - r.h) } }
  #cropped(was: Rect, grip: Grip | undefined, from: Point, t: Touch) {
    const all = this.#all, at = holding(all, t.at)
    if (grip) this.liveCrop = edgesOf(grip, was, at, Math.min(16 * this.unit, this.size.w, this.size.h))
    else if (!sameRect(was, all) && has(was, from)) this.liveCrop = this.#slid(was, t.at[0] - from[0], t.at[1] - from[1])
    else if (far(from, t.at) > 16 * this.unit) { const start = holding(all, from); this.liveCrop = around([start, holding(all, t.straight ? square(start, at) : at)]) }
  }

  // MARK: Its keys, and what a screen reader says

  /** A letter for each tool, a digit for each color, [ and ] for the width, and the space bar to put a mark in the middle. */
  key(key: string): boolean {
    const tool = ({ p: 'pen', a: 'arrow', s: 'shape', t: 'text', n: 'number', h: 'hide', c: 'crop' } as const)[key.toLowerCase()], color = colors[+key - 1]
    if (tool) this.pick(tool)
    else if (color && key.trim()) this.color = color
    else if (key === '[') { if (this.#width > 0) this.width = this.#width - 1 as Width }
    else if (key === ']') { if (this.#width < 2) this.width = this.#width + 1 as Width }
    else if (key === ' ') this.place(this.tool)
    else return false
    return true
  }
  nameOf(m: Mark): string {
    const color = titled(m.color), what = m.kind === 'pen' ? `${color} drawing` : m.kind === 'arrow' ? `${color} arrow pointing ${direction(m)}` : m.kind === 'text' ? `Text, ${m.text ?? ''}`
      : m.kind === 'number' ? `Number ${this.first + this.numbers.indexOf(m.id)}` : m.kind === 'hide' ? 'Hidden area' : `${color} ${m.kind}`
    const [px, py] = middle(boundsOf(m)), a = this.area, x = (px - a.x) / a.w, y = (py - a.y) / a.h
    return `${what}, ${[y < 0.34 ? 'top' : y > 0.66 ? 'bottom' : '', x < 0.34 ? 'left' : x > 0.66 ? 'right' : ''].filter(Boolean).join(' ') || 'in the middle'}`
  }
}
function direction(m: Mark) {
  const [a, b] = m.points as [Point, Point], turn = Math.round(Math.atan2(b[1] - a[1], b[0] - a[0]) / (Math.PI / 4))
  return ['right', 'down and right', 'down', 'down and left', 'left', 'up and left', 'up', 'up and right'][(turn + 8) % 8]
}
