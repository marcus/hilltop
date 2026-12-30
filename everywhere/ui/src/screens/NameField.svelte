<script lang="ts">
  import { tick } from 'svelte'
  import { store } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'

  /** The name of a chat or a group. It stays a field for as long as there is something in it that isn't saved. */
  let { id, saved, kind, pencil = true, rename, focus }: { id: string; saved: string; kind: 'Chat' | 'Group'; /** Without it, a menu has the same. */ pencil?: boolean; rename: (title: string) => void; focus: () => void } = $props()
  let writing = $state(false), field = $state<HTMLInputElement>()
  const title = $derived(store.names[id] ?? saved), editing = $derived(writing || store.names[id] !== undefined)
  $effect(() => { void id; writing = false })
  export async function begin() { writing = true; await tick(); field?.select() }
  function typed(value: string) { if (value === saved) { delete store.names[id]; writing = true } else store.names[id] = value; store.keep() }
  function save() { const draft = title; writing = false; rename(draft); focus() }
  function key(e: KeyboardEvent) {
    if (e.isComposing || e.key !== 'Enter' && e.key !== 'Escape') return
    e.preventDefault(); e.stopPropagation()
    if (e.key === 'Enter') { save(); return }
    writing = false; delete store.names[id]; store.keep(); focus()
  }
</script>

<div class="name">
  {#if editing}<input bind:this={field} value={title} oninput={e => typed(e.currentTarget.value)} onkeydown={key} onblur={() => { if (!store.menu) writing = false }} placeholder="{kind} name" aria-label="{kind} name" spellcheck="false" autocomplete="off" />
  {:else}
    <!-- The button beside it does the same with the keyboard. -->
    <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions -->
    <h2 class={{ none: !title }} title={title || undefined} onclick={begin}>{title || `${kind} name`}</h2>
  {/if}
  {#if pencil || editing}<button class="tool" onmousedown={e => e.preventDefault()} onclick={() => editing ? save() : void begin()} aria-label={editing ? `Save ${kind} Name` : `Rename ${kind}`} title={editing ? `Save ${kind} Name` : `Rename ${kind}`}><Glyph name={editing ? 'check' : 'pencil'} size={16} /></button>{/if}
</div>

<style>
  .name { flex: 1; min-width: 0; display: flex; align-items: flex-start; gap: 4px; }
  h2 { flex: 1; min-width: 0; min-height: 28px; padding: 3px 0; font-size: var(--t-title); font-weight: 600; line-height: 1.35; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; overflow-wrap: anywhere; cursor: text; }
  .none { color: var(--secondary); }
  input { flex: 1; min-width: 0; height: 28px; margin: 0 4px 0 -8px; padding: 0 8px; font-size: var(--t-title); font-weight: 600; border-radius: var(--item); background: var(--field); box-shadow: inset 0 0 0 2px var(--accent); user-select: text; -webkit-user-select: text; }
  :global(.phone) { .name { align-items: center; } h2 { padding: 0; margin: 6px 0; min-height: 0; } input { height: 44px; margin: 0; padding: 0 12px; } }
</style>
