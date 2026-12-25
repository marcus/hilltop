import { cubicOut } from 'svelte/easing'

// The times in Theme.swift. With less motion asked for, everything is there at once.
export const still = () => matchMedia('(prefers-reduced-motion: reduce)').matches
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
