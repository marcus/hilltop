<script module lang="ts">
  import type { Face } from '../lib/icons'
  /** Someone who can be ticked. `about` is beside the name, and `refused` says why they can't be. */
  export interface Tick { id: string; name: string; about?: string; refused?: string; face: Omit<Face, 'name'> }
  /** Space chooses, and Enter does what the sheet is for, as in any form. */
  export function submits(e: KeyboardEvent) {
    if (e.key !== 'Enter') return
    e.preventDefault()
    if (!e.repeat) (e.currentTarget as HTMLElement).closest('form')?.querySelector<HTMLElement>('button:not([type=button])')?.click()
  }
</script>

<script lang="ts">
  import { placeIn } from '../lib/found'
  import { picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'

  /** People and agents, each with a tick. With more than eight, a field finds them. */
  let { rows, picked, label, onpick }: { rows: Tick[]; picked: string[]; label: string; onpick: (picked: string[]) => void } = $props()
  let words = $state(''), box = $state<HTMLElement>()
  const many = $derived(rows.length > 8), shown = $derived(many && words.trim() ? rows.filter(r => placeIn(r.name, words.trim())) : rows)
  const press = (id: string) => onpick(picked.includes(id) ? picked.filter(o => o !== id) : [...picked, id])
  function key(e: KeyboardEvent) {
    const by = { ArrowDown: 1, ArrowUp: -1 }[e.key], all = [...box!.querySelectorAll<HTMLElement>('button:not(:disabled)')], at = all.indexOf(document.activeElement as HTMLElement)
    if (!by) { submits(e); return }
    e.preventDefault(); all[Math.min(Math.max(at + by, 0), all.length - 1)]?.focus()
  }
</script>

{#if many}<div class="find"><Glyph name="search" size={15} /><input bind:value={words} placeholder="Find" aria-label="Find Someone" spellcheck="false" autocomplete="off" onkeydown={e => { if (e.key === 'ArrowDown') key(e); else if (e.key === 'Enter') e.preventDefault() }} /></div>{/if}
<!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
<div class={['rows', { many }]} role="group" aria-label={label} bind:this={box} onkeydown={key}>
  {#each shown as r (r.id)}
    {const on = $derived(picked.includes(r.id))}{const about = $derived(r.refused ?? r.about)}
    <button type="button" role="checkbox" aria-checked={on} disabled={!!r.refused} onclick={() => press(r.id)}>
      <img src={picture(r.face.icon, r.face.kind, r.face.photo, store.dark)} alt="" />
      <span class="who"><b>{r.name}</b>{#if about}<small>{about}</small>{/if}</span>
      <i class={{ on }}>{#if on}<Glyph name="check" size={12} />{/if}</i>
    </button>
  {:else}<p>Nobody of that name</p>{/each}
</div>

<style>
  .find { flex: none; display: flex; align-items: center; gap: 8px; min-height: 32px; padding: 0 12px; margin-bottom: 4px; border-radius: var(--pill); background: var(--control); color: var(--secondary); } .find:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  input { flex: 1; min-width: 0; height: 32px; color: var(--ink); user-select: text; -webkit-user-select: text; }
  .rows { display: grid; margin: 0 -8px; } .many { max-height: 300px; overflow-y: auto; }
  button { display: flex; align-items: center; gap: 10px; min-height: 40px; padding: 4px 8px; } button:not(:disabled):hover { background: var(--hover); } button:focus-visible { outline-offset: -2px; }
  img { width: 28px; height: 28px; flex: none; } :disabled img { opacity: 0.45; } :disabled { color: var(--secondary); }
  .who { flex: 1; min-width: 0; display: flex; flex-wrap: wrap; align-items: baseline; gap: 0 6px; overflow-wrap: anywhere; } b { font-weight: 400; } small { font-size: var(--t-second); color: var(--secondary); }
  i { width: 20px; height: 20px; flex: none; display: grid; place-items: center; border-radius: 50%; box-shadow: inset 0 0 0 1.5px var(--outline); color: var(--on-button); } .on { background: var(--button); box-shadow: none; } :disabled i { visibility: hidden; }
  p { padding: 10px 8px; color: var(--secondary); }
  :global(.phone) { .find, input { min-height: 48px; } .many { max-height: none; } button { min-height: 52px; gap: 12px; } img { width: 36px; height: 36px; } i { width: 24px; height: 24px; } }
</style>
