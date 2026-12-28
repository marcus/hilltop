<script lang="ts">
  import type { Snippet } from 'svelte'
  import { nextPanelFocus } from '../lib/live'
  import { phone } from '../lib/phone'
  import { dims, rises, sheet } from '../lib/sheet'
  import Glyph from './Glyph.svelte'

  // A sheet over the window. The keyboard stays in it, and goes back to where it was.
  let {
    title, onclose, outside = false, wide = false, compact = false, center = false, role = 'dialog', onkey, children,
  }: {
    title: string; onclose: () => void
    /** A press outside closes it too. Not where something may have been typed. */
    outside?: boolean; wide?: boolean; compact?: boolean; center?: boolean
    role?: 'dialog' | 'alertdialog'; onkey?: (e: KeyboardEvent) => void; children: Snippet
  } = $props()

  // In a form, Tab goes through the fields before the buttons. Close is always last.
  const buttons = 'button:not(:disabled, .close), [tabindex="0"]'
  const inForm = ['input:not(:disabled)', buttons, '.close']
  const onPage = ['input:not(:disabled), textarea, ' + buttons, '.close']
  const before = document.activeElement as HTMLElement | null
  function hold(el: HTMLElement) {
    // A field in it may have the keyboard already.
    if (!el.contains(document.activeElement)) el.focus({ preventScroll: true })
    // What opened it may be hidden until this has gone.
    return () => queueMicrotask(() => requestAnimationFrame(() => { if (document.activeElement === document.body && before?.isConnected) before.focus({ preventScroll: true }) }))
  }
  function key(e: KeyboardEvent & { currentTarget: HTMLElement }) {
    if (e.key === 'Escape' && !e.isComposing) { e.preventDefault(); e.stopPropagation(); onclose(); return }
    if (e.key === 'Tab' && !e.ctrlKey) {
      const el = e.currentTarget, all = (el.querySelector('form') ? inForm : onPage).flatMap(s => [...el.querySelectorAll<HTMLElement>(s)]).filter(o => o.offsetParent && o.tabIndex >= 0), at = all.indexOf(document.activeElement as HTMLElement)
      const next = nextPanelFocus(all.length, at, e.shiftKey)
      if (next >= 0) { e.preventDefault(); all[next]!.focus() }
      return
    }
    onkey?.(e)
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions, a11y_click_events_have_key_events -->
<div class={['behind', { veil: phone }]} transition:dims|global onpointerdown={e => { if (!phone && e.target === e.currentTarget) { e.preventDefault(); if (outside) onclose() } }} onclick={e => { if (phone && outside && e.target === e.currentTarget) onclose() }}>
  <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
  <div class={['panel floats', { wide, compact, center }]} {role} aria-modal="true" aria-label={title} tabindex="-1" onkeydown={key} transition:rises|global {@attach hold} {@attach sheet(onclose)}>
    <header><h2>{title}</h2><button type="button" class="close" onclick={onclose} aria-label="Close" title="Close"><Glyph name="close" /></button></header>
    {@render children()}
  </div>
</div>

<style>
  .behind { position: fixed; z-index: 20; inset: 0; display: grid; grid: minmax(0, 1fr) / minmax(0, 1fr); place-items: center; padding: 12px; background: color-mix(in srgb, var(--page), transparent 45%); }
  .panel { width: min(600px, 420px * max(1, var(--chrome))); max-width: 100%; max-height: 100%; overflow-y: auto; padding: 24px; border-radius: var(--panel); display: flex; flex-direction: column; gap: 20px; }
  .panel:focus { outline: 0; }
  .wide { --down: min(72px, 8vh); align-self: start; margin-top: var(--down); max-height: calc(100% - var(--down)); width: min(720px, 540px * max(1, var(--chrome))); padding: 20px 32px 28px; }
  .compact { width: min(400px, 100%); padding: 20px; gap: 14px; }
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
  :global(.phone) :is(.panel, .wide, .compact) { padding: 0 var(--side) max(16px, var(--foot)); margin: 0 auto; gap: 16px; align-self: end; width: 100%; }
  :global(.phone) header { position: sticky; z-index: 2; top: 0; padding-top: 8px; margin: -12px calc(-1 * var(--side)) -8px; padding-inline: var(--side) 4px; background: linear-gradient(var(--page) 85%, transparent); }
  :global(.phone) .close { width: 48px; height: 48px; margin: 0; }
  :global(.phone) .panel :global(.row) { min-height: 48px; }
  @media (max-width: 420px) { .panel, .wide, .compact { padding: 16px; } }
</style>