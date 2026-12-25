import { cubicOut } from 'svelte/easing'

// The times in Theme.swift. With less motion asked for, everything is there at once: wear() in look.ts says so, and app.css stops the rest.
export const still = () => document.documentElement.classList.contains('less-motion')
export const quick = () => ({ duration: still() ? 0 : 160, easing: cubicOut })
export const slide = () => ({ duration: still() ? 0 : 240, easing: cubicOut })

/** A picture where it lies in a smaller one's place, cut to it, and as it is. `within` is what it comes out from under, and `top` is for one that shows its top there. */
export function grown(el: HTMLElement, from: DOMRect, within: DOMRect, round: number, top = false): [Keyframe, Keyframe] {
  const to = el.getBoundingClientRect(), s = Math.max(from.width / to.width, from.height / to.height), x = from.left + from.width / 2 - (to.left + to.width / 2)
  const y = top ? from.top - to.top - (to.height - to.height * s) / 2 : from.top + from.height / 2 - (to.top + to.height / 2)
  const cut = { left: Math.max(from.left, within.left), right: Math.min(from.right, within.right), top: Math.max(from.top, within.top), bottom: Math.min(from.bottom, within.bottom) }
  // The part that shows, in the picture's own measure.
  const px = to.left + to.width / 2 + x - to.width * s / 2, py = to.top + to.height / 2 + y - to.height * s / 2
  const inset = [cut.top - py, px + to.width * s - cut.right, py + to.height * s - cut.bottom, cut.left - px].map(n => `${Math.max(n / s, 0)}px`).join(' ')
  return [{ transform: `translate(${x}px, ${y}px) scale(${s})`, clipPath: `inset(${inset} round ${round / s}px)` }, { transform: 'none', clipPath: 'inset(0px round 0px)' }]
}

/** For what moves from one place to another: the spring the Mac uses, which starts gently and doesn't swing. */
const spring = (t: number) => 1 - (1 + 26 * t) * Math.exp(-26 * t)
const curve = (seconds: number) => `linear(${Array.from({ length: 21 }, (_, i) => (spring(seconds * i / 20) / spring(seconds)).toFixed(4)).join(', ')})`
const glide = { duration: 300, easing: curve(0.3) }

/** Shows it this far from where it is, and on its way there. Another one on top adds to it, so nothing jumps and nobody waits. */
export function comes(el: Element, x: number, y: number, more: Keyframe = {}, time: KeyframeAnimationOptions = glide) {
  return el.animate([{ transform: `translate(${x}px, ${y}px)`, ...more }, { transform: 'translate(0, 0)' }], { ...time, composite: 'add' })
}

/** An emoji flies from where it was picked to its place, over everything. It was larger there. */
export function fly(to: HTMLElement, from: { x: number; y: number }) {
  const r = to.getBoundingClientRect(), it = document.createElement('span'), { font } = getComputedStyle(to)
  it.textContent = to.textContent; it.ariaHidden = 'true'
  Object.assign(it.style, { position: 'fixed', zIndex: '35', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px', font, pointerEvents: 'none' })
  document.body.append(it)
  const going = it.animate([{ transform: `translate(${from.x - r.left - r.width / 2}px, ${from.y - r.top - r.height / 2}px) scale(1.4)` }, { transform: 'none' }], { duration: 320, easing: curve(0.32) })
  going.onfinish = going.oncancel = () => it.remove()
}

/**
 * The rows of a conversation. What was there makes room for what comes, all at one speed, and your own words lift out of the box you wrote them in.
 * They are moved after everything is in its place, so reading, scrolling and writing never wait for them.
 */
export class Rows {
  private box: HTMLElement; private inside: HTMLElement; private over: HTMLElement
  #was: Map<HTMLElement, number> | undefined
  #lifted = new Map<HTMLElement, HTMLElement>()
  constructor(box: HTMLElement, inside: HTMLElement, over: HTMLElement) { this.box = box; this.inside = inside; this.over = over }

  /** How far down each one is that can be seen, without what is still on its way. */
  #places() {
    const all = new Map<HTMLElement, number>(), top = this.box.scrollTop
    for (let el = this.inside.lastElementChild as HTMLElement | null; el; el = el.previousElementSibling as HTMLElement | null) {
      all.set(el, el.offsetTop - top)
      if (el.offsetTop + el.offsetHeight < top) break
    }
    return all
  }
  /** Before something changes. */
  look() { if (!still()) this.#was ??= this.#places() }
  forget() { this.#was = undefined }
  get looked() { return !!this.#was }
  /** Afterwards. `row` is the message that has just come, `dots` how far down the reply was on its way, and `box` where the words were written. */
  settle(row?: HTMLElement, dots?: number, box?: { x: number; y: number }) {
    const was = this.#was, now = was && this.#places(), high = this.box.clientHeight
    this.#was = undefined
    if (!was || !now) return
    // It was there already, and only something about it changed.
    if (row && was.has(row)) row = undefined
    let room = 0
    for (const [el, at] of [...now].reverse()) {
      const before = was.get(el)
      if (before !== undefined) room = before - at
      const by = el === row && dots !== undefined ? dots - at : room
      // More than a window is another part of the chat, not a move.
      if (Math.abs(by) < 0.5 || Math.abs(by) > high) continue
      if (el !== row || !box) comes(el, 0, by)
      const lifted = this.#lifted.get(el)
      if (lifted) { lifted.style.top = parseFloat(lifted.style.top) - by + 'px'; comes(lifted, 0, by) }
    }
    if (row && box) this.#lift(row, box)
  }
  /** The conversation can't draw over the message box, so a copy goes, and the row shows when it gets there. */
  #lift(row: HTMLElement, from: { x: number; y: number }) {
    const it = row.cloneNode(true) as HTMLElement, r = row.getBoundingClientRect(), o = this.over.getBoundingClientRect(), body = row.querySelector('.body')!.getBoundingClientRect(), style = getComputedStyle(row)
    delete it.dataset.id; it.inert = true; it.ariaHidden = 'true'
    Object.assign(it.style, { position: 'absolute', left: r.left - o.left + 'px', top: r.top - o.top + 'px', width: r.width + 'px', margin: '0', paddingRight: style.paddingRight, pointerEvents: 'none' })
    this.over.append(it); this.#lifted.set(row, it)
    const waits = row.animate([{ opacity: 0 }, { opacity: 0 }], { duration: 2000 }), going = comes(it, from.x - body.left, from.y - r.bottom + 2)
    going.onfinish = going.oncancel = () => { waits.cancel(); it.remove(); this.#lifted.delete(row) }
  }
  /** Everything is where it belongs, now. */
  rest() { for (const el of [...this.inside.children, ...this.#lifted.values()]) for (const a of el.getAnimations()) if (a.effect instanceof KeyframeEffect && a.effect.composite === 'add') a.cancel() }
}
