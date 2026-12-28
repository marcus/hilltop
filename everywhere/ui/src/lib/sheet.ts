import { cubicOut } from 'svelte/easing'
import type { TransitionConfig } from 'svelte/transition'
import { closes } from './back'
import { still } from './motion'
import { phone } from './phone'

// On a phone, what floats beside its button elsewhere comes up from the bottom, within reach of a thumb.

const time = (ms: number) => ({ duration: phone && !still() ? ms : 0, easing: cubicOut })
const pulled = new WeakMap<Element, number>()

/** Up from the bottom, and down again from wherever a finger left it. */
export const rises = (el: Element): TransitionConfig => ({ ...time(240), css: (_, u) => { const from = pulled.get(el) ?? 0; return `transform: translateY(calc(${from * (1 - u)}px + ${u * 100}%))` } })
/** What is behind it gets darker. */
export const dims = (el: Element): TransitionConfig => ({ ...time(240), css: t => `background-color: color-mix(in srgb, var(--shade) ${t * 100}%, transparent)` })
/** One screen over another, from the side Back goes to. */
export const slides = (_: Element): TransitionConfig => ({ ...time(280), css: (_, u) => `transform: translateX(${u * 100}%)` })

/** Makes a sheet of it. Back closes it, and so does pulling it down, from anywhere in it that isn't scrolled. */
export const sheet = (close: () => void) => (el: HTMLElement) => {
  if (!phone) return
  el.classList.add('drawer')
  const gone = closes(close), stop = new AbortController(), on = { signal: stop.signal }
  let from: { x: number; y: number; at: number } | undefined, down = 0, takes = false, last = { y: 0, at: 0 }, speed = 0
  const scrolled = (t: EventTarget | null) => { for (let o = t as HTMLElement | null; o && el.contains(o); o = o.parentElement) if (o.scrollTop > 0 || o.isContentEditable || o instanceof HTMLTextAreaElement) return true; return false }
  const put = (y: number) => { down = y; pulled.set(el, y); el.style.transform = y ? `translateY(${y}px)` : '' }
  el.addEventListener('touchstart', e => {
    e.stopPropagation()
    const t = e.touches[0]!
    takes = false; speed = 0; el.style.transition = ''
    from = e.touches.length > 1 || scrolled(e.target) ? undefined : { x: t.clientX, y: t.clientY, at: e.timeStamp }
  }, { ...on, passive: true })
  el.addEventListener('touchmove', e => {
    e.stopPropagation()
    if (!from) return
    const t = e.touches[0]!, x = t.clientX - from.x, y = t.clientY - from.y
    if (!takes) { if (y <= 0 || Math.abs(x) > y) { if (Math.hypot(x, y) > 4) from = undefined; return } takes = true; last = { y: t.clientY, at: e.timeStamp } }
    if (e.cancelable) e.preventDefault()
    speed = (t.clientY - last.y) / Math.max(e.timeStamp - last.at, 1); last = { y: t.clientY, at: e.timeStamp }
    put(Math.max(0, y))
  }, { ...on, passive: false })
  const end = (e: TouchEvent) => {
    e.stopPropagation()
    if (!takes) return
    takes = false; from = undefined
    if (e.type === 'touchend' && (speed > 0.5 || down > el.offsetHeight * 0.35)) close()
    // It may have had a reason to stay.
    setTimeout(() => { if (!el.isConnected || el.inert) return; el.style.transition = 'transform 0.24s cubic-bezier(0.2, 0.8, 0.2, 1)'; put(0) }, e.type === 'touchend' && speed > 0.5 ? 300 : 0)
  }
  el.addEventListener('touchend', end, on); el.addEventListener('touchcancel', end, on)
  return () => { gone(); stop.abort() }
}
