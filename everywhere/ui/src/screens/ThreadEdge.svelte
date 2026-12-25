<script lang="ts">
  import { store } from '../lib/store.svelte'

  /** The edge of a thread, to drag or to move with the arrows. How wide fits is in Chat.svelte, and never changes what someone chose in a wider window. */
  let { moving }: { moving: () => void } = $props()
  let edge = $state<HTMLElement>(), from = $state.raw<{ x: number; wide: number }>(), now = $state(0), frame = 0
  const panel = () => edge!.parentElement!
  const wide = () => Math.round(panel().getBoundingClientRect().width)
  /** As wide as there is room for, and what that came to. */
  function set(to: number) { moving(); panel().parentElement!.style.setProperty('--want', to + 'px'); now = wide() }
  function keep() { store.threadWidth = now; panel().parentElement!.style.setProperty('--want', now + 'px'); store.keep() }
  function drag(e: PointerEvent) {
    if (!from) return
    const to = from.wide + from.x - e.clientX
    cancelAnimationFrame(frame); frame = requestAnimationFrame(() => { if (from) set(to) })
  }
  /** Where it was let go counts, also when that wasn't drawn yet. A press that went nowhere changes nothing. */
  function drop(e: PointerEvent) {
    if (!from) return
    cancelAnimationFrame(frame)
    if (e.type === 'pointerup' && e.clientX !== from.x) set(from.wide + from.x - e.clientX)
    from = undefined; if (now) keep()
  }
  function key(e: KeyboardEvent) {
    const by = e.key === 'ArrowLeft' ? 24 : e.key === 'ArrowRight' ? -24 : 0
    if (!by || e.ctrlKey || e.altKey) return
    e.preventDefault(); e.stopPropagation(); set(wide() + by); keep()
  }
</script>

<!-- svelte-ignore a11y_no_noninteractive_element_interactions, a11y_no_noninteractive_tabindex -->
<div class={{ dragging: from }} bind:this={edge} role="separator" aria-orientation="vertical" aria-label="Thread width" aria-valuenow={now || store.threadWidth || 420} aria-valuemin={288} aria-valuemax={640} title="Resize Thread" tabindex="0"
  onpointerdown={e => { if (e.button) return; from = { x: e.clientX, wide: wide() }; now = 0; e.currentTarget.setPointerCapture(e.pointerId) }} onmousedown={e => e.preventDefault()} onpointermove={drag} onpointerup={drop} onpointercancel={drop} onkeydown={key}></div>

<style>
  div { position: absolute; z-index: 7; inset: 0 auto 0 0; width: 12px; cursor: col-resize; touch-action: none; outline: 0; }
  div::before { content: ''; position: absolute; top: 50%; left: 4px; width: 3px; height: 32px; margin-top: -16px; border-radius: calc(2px * var(--round)); background: var(--outline); }
  div:hover::before, .dragging::before { background: var(--secondary); }
  div:focus-visible::before { width: 4px; background: var(--accent); }
</style>
