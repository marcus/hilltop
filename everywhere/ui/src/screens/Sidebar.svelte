<script lang="ts">
  import { brief, isActive, isUnread, preview } from '../lib/chats'
  import { people } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import { picture } from '../lib/icons'
  import { you } from '../lib/you.svelte'
  import Faces from './Faces.svelte'
  import Glyph from './Glyph.svelte'

  let rows = $state<HTMLElement>()
  $effect(() => { if (store.selection) rows?.querySelector('[aria-current]')?.scrollIntoView({ block: 'nearest' }) })
  const pinned = $derived(store.chats.filter(c => c.pinned_at).length)
</script>

<nav aria-label="Chats">
  <div class="top">
    <button class="you" onclick={() => (you.settings = true)} aria-label="Settings" title="Settings"><img src={picture(store.myIcon, 'person')} alt="" /></button>
    <button class="find" onclick={() => (store.jumping = true)} aria-label="Jump to a Chat" title="Jump to a Chat"><Glyph name="search" size={15} /><span>Jump to…</span><kbd>Ctrl K</kbd></button>
    <button class="round" onclick={() => people.begin()} aria-label="New Chat" title="New Chat"><Glyph name="compose" /></button>
  </div>
  <div class="rows" bind:this={rows}>
    {#each store.chats as chat, i (chat.id)}
      {const unread = $derived(isUnread(chat))}
      <button class={['row', { chosen: chat.id === store.selection && !store.starting, first: i === pinned && i > 0 }]} aria-current={chat.id === store.selection ? 'true' : undefined} onclick={() => store.show(chat.id)}>
        <span class={{ over: !isActive(chat) }}><Faces {chat} /></span>
        <span class="words">
          <span class="both"><b class="line">{chat.title}</b>{#if chat.pinned_at}<Glyph name="pin" size={11} />{/if}<time>{brief(chat.last_at ?? 0, store.now)}</time></span>
          <span class="both"><span class={['last line', { unread }]}>{preview(chat)}</span>{#if unread}<i><span class="unseen">Unread</span></i>{/if}</span>
        </span>
      </button>
    {/each}
  </div>
  {#if store.offline.size}<p class="offline" role="status"><Glyph name="offline" size={15} />Not connected. Trying again…</p>{/if}
</nav>

<style>
  nav { width: 264px; height: 100%; flex: none; display: flex; flex-direction: column; background: var(--sidebar); }
  .top { height: var(--header); flex: none; display: flex; align-items: center; gap: 8px; padding: 0 12px; }
  .you { flex: none; border-radius: 50%; } .you img { width: 36px; height: 36px; } .you:active { transform: scale(0.96); }
  .find { flex: 1; min-width: 0; height: 36px; display: flex; align-items: center; gap: 8px; padding: 0 12px; border-radius: var(--pill); background: var(--field); color: var(--secondary); }
  .find span { flex: 1; }
  .rows { flex: 1; overflow-y: auto; padding: 4px 8px 8px; }
  .row { width: 100%; display: flex; align-items: center; gap: 10px; min-height: 60px; padding: 8px 12px; margin-bottom: 2px; border-radius: var(--row); }
  .row:not(.chosen):hover { background: var(--hover); }
  .row:focus-visible { outline-offset: -2px; }
  .first { margin-top: 10px; }
  .over { opacity: 0.55; }
  .words { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
  .both { display: flex; align-items: center; gap: 6px; color: var(--secondary); }
  .both b { flex: 1; font-weight: 600; color: var(--ink); }
  time { font-size: var(--t-detail); }
  .last { flex: 1; font-size: var(--t-second); }
  .unread { font-weight: 600; color: var(--ink); }
  i { width: 8px; height: 8px; border-radius: 50%; background: var(--accent); flex: none; }
  .offline { display: flex; align-items: center; justify-content: center; gap: 6px; padding: 10px; font-size: var(--t-second); color: var(--secondary); }
  @media (max-width: 640px) { nav { width: 100%; } }
</style>
