<script lang="ts">
  import { birdOf, picture } from '../lib/icons'
  import { still } from '../lib/motion'
  import { store } from '../lib/store.svelte'

  /** Your bird in an empty chat, which hops now and then. When someone joins, it meets theirs. Nothing runs between hops but a clock. */
  let { icon, photo, kind, size, greets }: { icon: string; photo?: string; kind: 'person' | 'agent'; size: number; /** Tweets once, this many seconds after it is there, and then rests. */ greets?: number } = $props()
  const beak = $derived(photo ? undefined : birdOf(icon))
  /** From 0 to 1 while it tweets. */
  let at = $state(0)
  const hop = $derived(Math.sin(Math.PI * Math.min(1, at / 0.66)))
  $effect(() => {
    if (still()) return
    const once = greets, short = !beak
    let clock = 0, frame = 0
    const tweet = () => {
      const since = performance.now()
      const step = (now: number) => { const t = Math.max(0, now - since) / 680; at = t < 1 ? t : 0; if (t < 1) frame = requestAnimationFrame(step) }
      frame = requestAnimationFrame(step)
    }
    const wait = () => { clock = window.setTimeout(() => { if (!document.hidden) tweet(); if (once === undefined) wait() }, (once ?? 5 + Math.random() * 2) * 1000) }
    // Only a bird sings by itself. Any other icon greets with a hop.
    if (!short || once !== undefined) wait()
    return () => { clearTimeout(clock); cancelAnimationFrame(frame); at = 0 }
  })
  /** Three short marks that rise from the beak and fade. */
  const marks = $derived(!beak || at <= 0.1 ? '' : [-1, 0, 1].map(i => {
    const way = (beak.angle + i * 30) * Math.PI / 180, start = 6 + at * 24
    const point = (r: number) => `${beak.x + Math.cos(way) * r} ${beak.y + Math.sin(way) * r - at * at * 22}`
    return `M${point(start)}L${point(start + (i ? 7 : 10))}`
  }).join(''))
</script>

<span style:width="{size}px" style:height="{size}px" style:transform={at ? `translateY(${-5 * hop}px) rotate(${-7 * hop}deg)` : undefined} aria-hidden="true">
  <img src={picture(icon, kind, photo, store.dark)} alt="" decoding="sync" />
  {#if marks}<svg viewBox="0 0 100 100" opacity={Math.min(1, (at - 0.1) * 5, (1 - at) * 2)}><path d={marks} stroke-width={200 / size} /></svg>{/if}
</span>

<style>
  span { position: relative; display: block; } img, svg { position: absolute; inset: 0; width: 100%; height: 100%; }
  svg { overflow: visible; fill: none; stroke: var(--ink); stroke-linecap: round; }
</style>
