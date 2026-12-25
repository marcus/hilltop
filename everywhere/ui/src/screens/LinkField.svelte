<script lang="ts">
  import { addressIn } from '../lib/links'

  /** Asks where the selected words should go. `done` gets an address, nothing to take the link away, or `cancel` is called. */
  let { address, exists, near, done, cancel }: { address: string; exists: boolean; near: DOMRect; done: (address?: string) => void; cancel: () => void } = $props()
  // svelte-ignore state_referenced_locally
  let typed = $state(address), panel = $state<HTMLElement>(), left = $state(0), top = $state(0)
  const to = $derived(addressIn(typed.trim()))
  $effect(() => {
    const p = panel!.getBoundingClientRect()
    left = Math.max(8, Math.min(near.left + near.width / 2 - p.width / 2, innerWidth - p.width - 8)); top = Math.max(8, near.top - p.height - 8)
    panel!.querySelector('input')!.select()
  })
  function key(e: KeyboardEvent) {
    if (e.isComposing) return
    if (e.key === 'Escape') { e.preventDefault(); cancel() }
    if (e.key === 'Tab') {
      const all = [...panel!.querySelectorAll<HTMLElement>('input, button:enabled')], i = all.indexOf(document.activeElement as HTMLElement)
      e.preventDefault(); all[(i + (e.shiftKey ? -1 : 1) + all.length) % all.length]!.focus()
    }
    e.stopPropagation()
  }
</script>

<svelte:window onresize={cancel} />
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="behind" onpointerdown={e => { if (e.target === e.currentTarget) { e.preventDefault(); cancel() } }} onkeydown={key}>
  <form class="floats" aria-label="Link" bind:this={panel} style:left="{left}px" style:top="{top}px" onsubmit={e => { e.preventDefault(); if (to) done(to) }}>
    <input bind:value={typed} placeholder="Address" aria-label="Address" spellcheck="false" autocomplete="off" />
    {#if exists}<button type="button" class="other" onclick={() => done()}>Remove</button>{/if}
    <button disabled={!to}>{exists ? 'Change' : 'Add Link'}</button>
  </form>
</div>

<style>
  .behind { position: fixed; z-index: 19; inset: 0; cursor: default; }
  form { position: absolute; display: flex; gap: 8px; padding: 12px; max-width: calc(100% - 16px); }
  input { width: 230px; min-width: 0; min-height: 32px; padding: 0 12px; border-radius: var(--pill); box-shadow: inset 0 0 0 1px var(--outline); user-select: text; -webkit-user-select: text; }
  input:focus { box-shadow: inset 0 0 0 2px var(--accent); }
  button { flex: none; min-height: 32px; padding: 0 14px; font-weight: 500; border-radius: var(--pill); background: var(--button); color: var(--on-button); }
  .other, button:disabled { background: var(--control); } .other { color: var(--ink); } button:disabled { color: var(--secondary); }
  button:active { transform: scale(0.97); }
</style>
