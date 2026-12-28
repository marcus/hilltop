import { phone } from './phone'

/** What there is room for. Whether this is a phone at all is decided in phone.ts, and nowhere else. */
class Room {
  /** The list or a chat, not both. A tablet and an open fold have room for the two, unless the text is very large. */
  one = $state(false)
  /** How much larger than usual someone reads. */
  scale = $state(1)
  /** The size of everything, without the keyboard, and what the phone itself covers of it at the top and at the bottom. */
  width = $state(innerWidth)
  height = $state(innerHeight)
  top = $state(0)
  bottom = $state(0)
  /** What to call this device, where Settings talks about it. */
  readonly here = !phone ? 'computer' : Math.min(screen.width, screen.height) < 600 ? 'phone' : 'tablet'

  constructor() {
    if (!phone) {
      const narrow = matchMedia('(max-width: 640px)')
      this.one = narrow.matches; narrow.addEventListener('change', e => (this.one = e.matches))
      addEventListener('resize', () => { this.width = innerWidth; this.height = innerHeight })
      return
    }
    const app = document.getElementById('app')!, edges = document.createElement('i')
    edges.style.cssText = 'position:absolute;visibility:hidden;padding:var(--safe-top) 0 var(--foot)'; document.body.append(edges)
    const look = () => {
      this.width = app.clientWidth; this.height = app.clientHeight
      const { paddingTop, paddingBottom } = getComputedStyle(edges)
      this.top = parseFloat(paddingTop) || 0; this.bottom = parseFloat(paddingBottom) || 0
      this.scale = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--text-scale')) || 1
      // By the screen and not the window, which gets lower when the keyboard opens.
      this.one = Math.min(screen.width, screen.height) < 600 || innerWidth < 600 * Math.sqrt(this.scale)
      const { classList } = document.documentElement
      classList.toggle('one', this.one); classList.toggle('large', this.scale > 1.45)
    }
    look()
    let keyboard = 0
    // After phone.ts has put the numbers in the page.
    addEventListener('hilltop-metrics', e => queueMicrotask(() => {
      look()
      const now = (e as CustomEvent<{ keyboard?: number }>).detail?.keyboard ?? 0
      // Someone put the keyboard away, so nobody is writing. The buttons for writing go as well.
      if (keyboard && !now) (document.activeElement as HTMLElement | null)?.blur()
      keyboard = now
    }))
    addEventListener('resize', look); new ResizeObserver(look).observe(app)
  }
}
export const room = new Room()
