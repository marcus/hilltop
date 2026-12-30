<script lang="ts">
  import { openChatMembers } from '../lib/groups'
  import { store } from '../lib/store.svelte'
  import type { OpenChat } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import Panel from './Panel.svelte'

  /** The open chats of a group. Pressing one looks inside, and joins nothing. */
  let { groupId }: { groupId: string } = $props()
  const group = $derived(store.group(groupId))
  const list = $derived(store.openChats.get(groupId))
  const sorted = $derived(list && [...list].sort((a, b) => a.title.localeCompare(b.title, undefined, { numeric: true, sensitivity: 'base' })))
  const title = $derived(group ? `Chats in ${group.title}` : 'Browse Chats')
  const close = () => { store.browsingIn = undefined; store.wrong('') }
  const visit = (c: OpenChat) => { if (group) store.visitOpen(c, group) }

  let rowsEl = $state<HTMLElement>()
  function key(e: KeyboardEvent) {
    if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return
    const all = [...(rowsEl?.querySelectorAll<HTMLElement>('button.chat-row') ?? [])]
    if (!all.length) return
    const i = all.indexOf(document.activeElement as HTMLElement)
    const next = i < 0 ? 0 : Math.min(Math.max(i + (e.key === 'ArrowDown' ? 1 : -1), 0), all.length - 1)
    all[next]?.focus()
    e.preventDefault()
  }
</script>

<Panel {title} outside={true} compact onclose={close} onkey={key}>
  {#if sorted?.length}
    <div class="rows" bind:this={rowsEl}>
      {#each sorted as c (c.id)}
        <button type="button" class="chat-row" onclick={() => visit(c)}>
          <span class="mark"><Glyph name="hash" size={15} /></span>
          <span class="about"><b class="line">{c.title}</b><span class="who line">{openChatMembers(c, group)}</span></span>
          {#if c.joined}<span class="joined">Joined</span>{/if}
        </button>
      {/each}
    </div>
  {:else}
    <div class="state">
      {#if sorted}
        <p>General is the only open chat.</p>
        <button type="button" class="act first" onclick={() => store.beginStartingIn(groupId)}>New Chat</button>
      {:else if store.problem}
        <p role="alert">{store.problem}</p>
        <button type="button" class="act" onclick={() => store.browse(groupId)}>Try Again</button>
      {:else}
        <span class="spin" aria-label="Looking for chats"></span>
      {/if}
    </div>
  {/if}
</Panel>

<style>
  .rows { max-height: 320px; overflow-y: auto; margin: -6px -8px -8px; display: flex; flex-direction: column; }
  .chat-row { display: flex; align-items: center; gap: 8px; min-height: 48px; padding: 6px 8px; border-radius: var(--item); text-align: left; }
  .chat-row:hover { background: var(--hover); }
  .mark { width: 20px; flex: none; display: grid; place-items: center; color: var(--secondary); }
  .about { flex: 1; min-width: 0; display: grid; gap: 2px; }
  b { font-weight: 500; color: var(--ink); }
  .who, .joined { font-size: var(--t-second); color: var(--secondary); }
  .joined { flex: none; margin-left: 8px; }
  .state { min-height: 160px; display: grid; place-items: center; align-content: center; gap: 16px; padding: 24px; text-align: center; }
  :global(.phone) .rows { max-height: none; margin: 0 -8px; } :global(.phone) .chat-row { min-height: 60px; gap: 12px; }
</style>