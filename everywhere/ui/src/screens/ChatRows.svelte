<script lang="ts">
  import { openChatAsChat, roomsOf, type Room } from '../lib/groups'
  import { onlyOnce } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { ChatGroup } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** The chats of a group and who is in each. Pressing one you aren't in looks inside, and joins nothing. */
  let { group, gone }: { group: ChatGroup; /** Someone went to one of them. */ gone: () => void } = $props()
  const rooms = $derived(roomsOf(group, store.chats, store.openChats.get(group.id)))
  let joining = $state<string>()
  // What it is about goes with the sheet around it.
  function open(r: Room) { const of = group; onlyOnce(); gone(); if (r.chat) store.openFromList(r.id); else store.visitOpen(r.open!, of) }
  async function join(r: Room) {
    if (joining) return
    joining = r.id
    await store.joinFrom(r.open!, group)
    joining = undefined
    if (!store.problem) gone()
  }
</script>

<div class="rooms">
  {#each rooms as r (r.id)}
    <div class="room">
      <button type="button" class="in" onclick={() => open(r)} aria-label="{r.title}, {r.who}{r.listed ? '' : ', Only its members see it'}">
        <span class="mark" title={r.listed ? undefined : 'Only its members see it'}><Glyph name={r.listed ? 'hash' : 'lock'} size={r.listed ? 15 : 14} /></span>
        <span class="about"><b>{r.title}</b><small>{r.who}</small></span>
      </button>
      {#if r.chat}<button type="button" class="act" onclick={() => open(r)} aria-label="Open {r.title}">Open</button>
      {:else}<button type="button" class="act first" disabled={!!joining} onclick={() => void join(r)} aria-label="Join {r.title}">{joining === r.id ? 'Joining…' : 'Join'}</button>{/if}
    </div>
  {/each}
</div>

<style>
  .rooms { display: grid; grid-template-columns: minmax(0, 1fr); }
  .room { display: flex; align-items: center; gap: 8px; }
  .in { flex: 1; min-width: 0; display: flex; align-items: center; gap: 8px; min-height: 48px; margin-left: -4px; padding: 6px 4px; } .in:hover { background: var(--hover); }
  .mark { width: 20px; flex: none; display: grid; place-items: center; color: var(--secondary); }
  .about { flex: 1; min-width: 0; display: grid; gap: 1px; overflow-wrap: anywhere; } b { font-weight: 500; } small { font-size: var(--t-second); color: var(--secondary); display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; }
  .act { min-height: 28px; padding: 3px 12px; }
  :global(.phone) { .in { min-height: 56px; gap: 12px; } .act { min-height: 48px; padding: 8px 18px; } }
  :global(.phone.large) .room { flex-wrap: wrap; justify-content: flex-end; } :global(.phone.large) .in { flex-basis: 9em; }
</style>
