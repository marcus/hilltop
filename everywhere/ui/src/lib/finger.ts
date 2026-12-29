import { mount, unmount } from 'svelte'
import Glyph from '../screens/Glyph.svelte'
import { still } from './motion'

// What a finger does that a pointer doesn't.

/** A light tap you can feel. */
export const tap = () => { navigator.vibrate?.(10) }

/** A finger rests on nothing, and what it touched last would keep the look of having the pointer on it. So that look is for what is pressed. */
export function pressesInsteadOfHovers() {
  const go = (rules: CSSRuleList) => { for (const r of rules) { if (r instanceof CSSStyleRule && r.selectorText.includes(':hover')) r.selectorText = r.selectorText.replaceAll(':hover', ':active'); if ('cssRules' in r) go(r.cssRules as CSSRuleList) } }
  for (const s of document.styleSheets) go(s.cssRules)
}

/** Two fingers on a picture. Says how much further apart they are than a moment ago, around which point, and how far that has moved. */
export class Pair {
  #at = new Map<number, { x: number; y: number }>()
  get two() { return this.#at.size > 1 }
  get none() { return !this.#at.size }
  down(e: PointerEvent) { if (e.pointerType === 'touch') this.#at.set(e.pointerId, { x: e.clientX, y: e.clientY }) }
  up(e: PointerEvent) { this.#at.delete(e.pointerId) }
  #now() { const [a, b] = [...this.#at.values()] as [{ x: number; y: number }, { x: number; y: number }]; return { far: Math.max(Math.hypot(a.x - b.x, a.y - b.y), 1), clientX: (a.x + b.x) / 2, clientY: (a.y + b.y) / 2 } }
  move(e: PointerEvent) {
    if (!this.#at.has(e.pointerId)) return
    const was = this.two && this.#now()
    this.#at.set(e.pointerId, { x: e.clientX, y: e.clientY })
    if (!was) return
    const now = this.#now()
    return { ...now, by: now.far / was.far, x: now.clientX - was.clientX, y: now.clientY - was.clientY }
  }
}

/** What pulling a row to one side does. */
export interface Pull { icon: 'reply' | 'pin' | 'check' | 'dot' | 'trash'; go: () => void }
const catches = 60, size = 32

/**
 * Pull a row sideways and let go. It follows the finger, and a light tap says when letting go will do it.
 * `what` gives nothing where there is nothing to do that way. Scrolling and anything under the finger that scrolls sideways go first: see touch-action in phone.css.
 */
export const pulls = (rows: string, what: (row: HTMLElement, way: -1 | 1) => Pull | undefined) => (box: HTMLElement) => {
  let start: { id: number; x: number; y: number } | undefined, on: { row: HTMLElement; way: -1 | 1; pull: Pull; mark: HTMLElement; drawn: object } | undefined, far = 0, caught = false
  const stop = new AbortController(), signal = { signal: stop.signal }
  const put = (to: number) => {
    // It gives way a little after it catches, and no further.
    far = to <= catches ? Math.max(0, to) : catches + 40 * (1 - 1 / ((to - catches) / 80 + 1))
    const near = Math.min(far / catches, 1), { row, way, mark } = on!
    row.style.transform = `translateX(${far * way}px)`
    // Halfway into the room the row leaves.
    mark.style.transform = `translateX(${-way * (far - Math.max(far, size) / 2 - size / 2 + 4)}px) scale(${0.6 + 0.4 * near})`; mark.style.opacity = String(near)
  }
  box.addEventListener('pointerdown', e => { if (e.pointerType !== 'mouse' && e.isPrimary && !on) start = { id: e.pointerId, x: e.clientX, y: e.clientY } }, signal)
  box.addEventListener('pointermove', e => {
    if (!start || e.pointerId !== start.id) return
    const x = e.clientX - start.x, y = e.clientY - start.y
    if (!on) {
      if (Math.hypot(x, y) < 10) return
      const way = x < 0 ? -1 : 1, row = (e.target as Element).closest<HTMLElement>(rows), pull = Math.abs(x) > Math.abs(y) * 1.5 && row ? what(row, way) : undefined
      if (!row || !pull) { start = undefined; return }
      const mark = document.createElement('span'), high = row.offsetHeight
      mark.className = pull.icon === 'trash' ? 'pulled deletes' : 'pulled'; mark.ariaHidden = 'true'; mark.style[way < 0 ? 'left' : 'right'] = '100%'
      mark.style.top = (high > 160 ? Math.min(Math.max(start.y - row.getBoundingClientRect().top, size), high - size) : high / 2) - size / 2 + 'px'
      row.style.transition = ''; row.append(mark)
      on = { row, way, pull, mark, drawn: mount(Glyph, { target: mark, props: { name: pull.icon, size: 16 } }) }
      box.setPointerCapture(e.pointerId)
      // From here, so it doesn't jump by as far as it took to be sure.
      start.x = e.clientX
    }
    put((e.clientX - start.x) * on.way)
    if (far >= catches !== caught) { caught = !caught; on.mark.classList.toggle('caught', caught); if (caught) tap() }
  }, signal)
  const end = (e: PointerEvent) => {
    if (e.pointerId !== start?.id) return
    start = undefined
    if (!on) return
    const { row, pull, mark, drawn } = on, does = caught && e.type === 'pointerup'
    on = undefined; caught = false
    const back = still() ? undefined : row.animate([{ transform: row.style.transform }, { transform: 'none' }], { duration: 240, easing: 'cubic-bezier(0.2, 0.8, 0.2, 1)' })
    row.style.transform = ''
    const rest = () => { void unmount(drawn); mark.remove() }
    if (back) back.onfinish = back.oncancel = rest; else rest()
    if (does) pull.go()
  }
  box.addEventListener('pointerup', end, signal); box.addEventListener('pointercancel', end, signal)
  return () => stop.abort()
}
