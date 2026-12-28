<script lang="ts">
  import type { Snippet } from 'svelte'

  /** A small panel under or beside the button that opened it. The same spot closes it, and so does Esc. */
  let { anchor, label, width = 288, side, close, children }: { anchor: HTMLElement; label: string; width?: number; side?: 'right'; close: () => void; children: Snippet } = $props()
  let panel = $state<HTMLElement>(), left = $state(0), top = $state(0)

  function place() {
    if (!panel) return
    const a = anchor.getBoundingClientRect(), p = panel.getBoundingClientRect()
    if (side === 'right') {
      left = Math.min(a.right + 8, innerWidth - p.width - 8)
      top = Math.max(8, Math.min(a.top - 4, innerHeight - p.height - 8))
      return
    }
    const under = a.bottom + 8
    left = Math.max(8, Math.min(a.left + a.width / 2 - p.width / 2, innerWidth - p.width - 8))
    top = Math.max(8, under + p.height <= innerHeight - 8 ? under : a.top - p.height - 8 >= 8 ? a.top - p.height - 8 : innerHeight - p.height - 8)
  }
  const stops = () => [...panel!.querySelectorAll<HTMLElement>('button, input, [tabindex="0"]')].filter(e => !e.hasAttribute('disabled'))
  $effect(() => {
    const before = document.activeElement as HTMLElement | null, watch = new ResizeObserver(place)
    place(); watch.observe(panel!)
    ;(panel!.querySelector<HTMLElement>('[data-first]') ?? panel!).focus({ preventScroll: true })
    return () => { watch.disconnect(); if (!document.activeElement || document.activeElement === document.body || panel?.contains(document.activeElement)) (before && before !== document.body ? before : anchor).focus({ preventScroll: true }) }
  })
  function key(e: KeyboardEvent) {
    if (e.key === 'Escape') { e.preventDefault(); close() }
    else if (e.key === 'Tab' && !e.ctrlKey) {
      // It stays in here until it's closed.
      const all = stops(), i = all.indexOf(document.activeElement as HTMLElement)
      e.preventDefault(); all[(i + (e.shiftKey ? -1 : 1) + all.length) % all.length]?.focus()
    } else if (e.ctrlKey) return
    e.stopPropagation()
  }
</script>

<svelte:window onresize={place} onkeydown={e => { if (e.key === 'Escape' && !e.defaultPrevented) { e.preventDefault(); e.stopPropagation(); close() } }} />
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="behind" onmousedown={e => { if (e.target === e.currentTarget) { e.preventDefault(); close() } }} oncontextmenu={e => e.preventDefault()} onkeydown={key}>
  <div class="floats" role="dialog" aria-label={label} tabindex="-1" bind:this={panel} style:left="{left}px" style:top="{top}px" style:width="calc({width}px * var(--chrome))">{@render children()}</div>
</div>

<style>
  .behind { position: fixed; z-index: 19; inset: 0; cursor: default; }
  .floats { position: absolute; max-width: calc(100% - 16px); max-height: calc(100% - 16px); overflow-y: auto; outline: 0; animation: appear var(--quick) ease-out; }
  @keyframes appear { from { opacity: 0; } }
</style>
