<script lang="ts">
  import { openChatMembers } from '../lib/groups'
  import { store } from '../lib/store.svelte'
  import type { OpenChat } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** The open chats of a group. Pressing one looks inside, and joins nothing. */
  let { groupId }: { groupId: string } = $props()
  const group = $derived(store.group(groupId))
  const list = $derived(store.openChats.get(groupId))
  const sorted = $derived.by(() => {
    if (!list) return undefined
    const general = group?.general
    return [...list].sort((a, b) => (a.id === general ? 0 : 1) - (b.id === general ? 0 : 1) || a.title.localeCompare(b.title, undefined, { numeric: true, sensitivity: 'base' }))
  })
  const title = $derived(group ? `Chats in ${group.title}` : 'Browse Chats')
  const close = () => { store.browsingIn = undefined; store.wrong('') }
  const visit = (c: OpenChat) => { if (group) store.visitOpen(c, group) }

  let box = $state<HTMLElement>()
  $effect(() => { void groupId; box?.focus({ preventScroll: true }) })

  function key(e: KeyboardEvent) {
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(); return }
    if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return
    const all = [...(box?.querySelectorAll<HTMLElement>('button.row') ?? [])]
    if (!all.length) return
    const i = all.indexOf(document.activeElement as HTMLElement)
    const next = i < 0 ? 0 : Math.min(Math.max(i + (e.key === 'ArrowDown' ? 1 : -1), 0), all.length - 1)
    all[next]?.focus()
    e.preventDefault()
  }
</script>

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
<div class="behind" onclick={e => { if (e.target === e.currentTarget) close() }} onkeydown={key}>
  <div class="sheet floats" role="dialog" aria-modal="true" aria-label={title} tabindex="-1" bind:this={box}>
    <header>
      <h2 class="line">{title}</h2>
      <button type="button" class="tool" onclick={close} aria-label="Close" title="Close"><Glyph name="close" size={16} /></button>
    </header>
    {#if sorted}
      <div class="rows">
        {#each sorted as c (c.id)}
          <button type="button" class="row" onclick={() => visit(c)}>
            <span class="mark"><Glyph name="hash" size={15} /></span>
            <span class="about"><b class="line">{c.title}</b><span class="who line">{openChatMembers(c, group)}</span></span>
            {#if c.joined}<span class="joined">Joined</span>{/if}
          </button>
        {/each}
      </div>
    {:else}
      <div class="state">
        {#if store.problem}
          <p role="alert">{store.problem}</p>
          <button type="button" class="act" onclick={() => store.browse(groupId)}>Try Again</button>
        {:else}
          <span class="spin" aria-label="Looking for chats"></span>
        {/if}
      </div>
    {/if}
  </div>
</div>

<style>
  .behind { position: fixed; z-index: 20; inset: 0; display: grid; place-items: center; padding: 16px; background: color-mix(in srgb, var(--page), transparent 45%); }
  .sheet { width: min(400px, 100%); height: min(420px, 100%); display: flex; flex-direction: column; border-radius: var(--panel); overflow: hidden; }
  header { flex: none; display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 20px 20px 8px; }
  h2 { flex: 1; font-size: calc(18px * var(--chrome)); font-weight: 600; color: var(--ink); }
  .tool { width: 28px; height: 28px; flex: none; display: grid; place-items: center; color: var(--secondary); border-radius: var(--item); } .tool:hover { background: var(--hover); color: var(--ink); }
  .rows { flex: 1; overflow-y: auto; padding: 4px 12px 12px; display: flex; flex-direction: column; }
  .row { display: flex; align-items: center; gap: 8px; min-height: 48px; padding: 6px 8px; border-radius: var(--item); text-align: left; }
  .row:hover { background: var(--hover); }
  .mark { width: 20px; flex: none; display: grid; place-items: center; color: var(--secondary); }
  .about { flex: 1; min-width: 0; display: grid; gap: 2px; }
  b { font-weight: 500; color: var(--ink); }
  .who, .joined { font-size: var(--t-second); color: var(--secondary); }
  .joined { flex: none; margin-left: 8px; }
  .state { flex: 1; display: grid; place-items: center; align-content: center; gap: 16px; padding: 24px; text-align: center; }
</style>
