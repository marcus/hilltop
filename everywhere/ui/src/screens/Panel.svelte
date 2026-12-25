<script lang="ts">
  import type { Snippet } from 'svelte'
  import Glyph from './Glyph.svelte'

  // A sheet over the window. The keyboard stays in it, and goes back to where it was.
  let { title, onclose, outside = false, wide = false, center = false, children }: { title: string; onclose: () => void; /** A press outside closes it too. Not where something may have been typed. */ outside?: boolean; wide?: boolean; center?: boolean; children: Snippet } = $props()

  // In a form, Tab goes through the fields before the buttons. Close is always last.
  const buttons = 'button:not(:disabled, .close), [tabindex="0"]', inForm = ['input:not(:disabled)', buttons, '.close'], onPage = ['textarea, ' + buttons, '.close']
  const before = document.activeElement as HTMLElement | null
  function hold(el: HTMLElement) {
    // A field in it may have the keyboard already.
    if (!el.contains(document.activeElement)) el.focus({ preventScroll: true })
    // What opened it may be hidden until this has gone.
    return () => queueMicrotask(() => requestAnimationFrame(() => { if (document.activeElement === document.body && before?.isConnected) before.focus({ preventScroll: true }) }))
  }
  function key(e: KeyboardEvent & { currentTarget: HTMLElement }) {
    if (e.key !== 'Tab' || e.ctrlKey) return
    const el = e.currentTarget, all = (el.querySelector('form') ? inForm : onPage).flatMap(s => [...el.querySelectorAll<HTMLElement>(s)]).filter(o => o.offsetParent && o.tabIndex >= 0), at = all.indexOf(document.activeElement as HTMLElement)
    if (!all.length) return
    e.preventDefault()
    all[at < 0 ? (e.shiftKey ? all.length - 1 : 0) : (at + (e.shiftKey ? -1 : 1) + all.length) % all.length]!.focus()
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="behind" onpointerdown={e => { if (e.target === e.currentTarget) { e.preventDefault(); if (outside) onclose() } }}>
  <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
  <div class={['panel floats', { wide, center }]} role="dialog" aria-modal="true" aria-label={title} tabindex="-1" onkeydown={key} {@attach hold}>
    <header><h2>{title}</h2><button class="close" onclick={onclose} aria-label="Close" title="Close"><Glyph name="close" /></button></header>
    {@render children()}
  </div>
</div>

<style>
  .behind { position: fixed; z-index: 20; inset: 0; display: grid; grid: minmax(0, 1fr) / minmax(0, 1fr); place-items: center; padding: 12px; background: color-mix(in srgb, var(--page), transparent 45%); }
  .panel { width: min(600px, 420px * max(1, var(--chrome))); max-width: 100%; max-height: 100%; overflow-y: auto; padding: 24px; border-radius: var(--panel); display: flex; flex-direction: column; gap: 20px; }
  .panel:focus { outline: 0; } .wide { --down: min(72px, 8vh); align-self: start; margin-top: var(--down); max-height: calc(100% - var(--down)); width: min(720px, 540px * max(1, var(--chrome))); padding: 20px 32px 28px; }
  header { display: flex; align-items: center; gap: 12px; } h2 { flex: 1; min-width: 0; overflow-wrap: anywhere; font-size: calc(18px * var(--chrome)); line-height: 1.25; font-weight: 600; }
  .close { width: 28px; height: 28px; flex: none; margin-right: -5px; display: grid; place-items: center; color: var(--secondary); } .close:hover { color: var(--ink); }
  .center { text-align: center; } .center h2 { text-align: left; }
  /* What every sheet is made of. */
  .panel :global { 
    form { display: flex; flex-direction: column; gap: 20px; }
    .fields { display: flex; flex-direction: column; gap: 16px; }
    .small { font-size: var(--t-second); color: var(--secondary); }
    .plain { color: var(--secondary); }
    .wrong { font-size: var(--t-second); color: var(--alert); overflow-wrap: anywhere; }
    /* What it is at the left, and what it's set to at the right. */
    .row { display: flex; align-items: center; gap: 12px; min-height: 40px; padding: 4px 0; } .row > :first-child { flex: 1 0 auto; } .value { color: var(--secondary); }
    .acts { display: flex; flex-wrap: wrap; justify-content: space-between; gap: 12px; }
  }
  @media (max-width: 420px) { .panel, .wide { padding: 16px; } }
</style>
