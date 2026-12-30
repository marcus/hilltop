<script lang="ts">
  import { isActive, isUnread } from '../lib/chats'
  import { countLine, isListed, isOpenChat, roomsIn } from '../lib/groups'
  import { said } from '../lib/markdown'
  import { info } from '../lib/info.svelte'
  import { store, type Item } from '../lib/store.svelte'
  import type { Chat, ChatGroup } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import Popover from './Popover.svelte'

  /** The chats of a group, beside its tile in the collapsed sidebar. */
  let { group, anchor, close }: { group: ChatGroup; anchor: HTMLElement; close: () => void } = $props()
  const chats = $derived(roomsIn(store.chats, group, store.looking)), more = $derived((group.joinable ?? 0) - chats.filter(isOpenChat).length)

  /** Nothing is known here any more once this is closed. */
  function leave(go: (id: string) => void) { const id = group.id; close(); go(id) }
  function open(c: Chat) { close(); store.openFromList(c.id) }
  function menu(e: MouseEvent, items: Item[]) {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect(), pointed = e.type === 'contextmenu'
    e.preventDefault(); close()
    store.menu = { x: pointed ? e.clientX : r.left, y: pointed ? e.clientY : r.bottom + 4, items }
  }
</script>

<Popover {anchor} {close} side="right" width={240} label={group.title}>
  <div class="list">
    <header>
      <button class="whole" onclick={e => leave(id => info.openGroup(id, !e.detail))} oncontextmenu={e => menu(e, info.groupChoices(group, false))} title="People and chats in {group.title}"><b class="line">{group.title}</b><small class="line">{countLine(group.members)}</small></button>
      {#if isActive(group)}<button class="plus" onclick={e => menu(e, info.additions(group))} aria-haspopup="menu" aria-label="Add to {group.title}" title="Add to {group.title}"><Glyph name="plus" size={16} /></button>{/if}
    </header>
    {#each chats as c, i (c.id)}
      {const unread = $derived(isUnread(c))}{const chosen = $derived(c.id === store.selection)}{const listed = $derived(isListed(c, group))}
      <button class={['item', { chosen, over: !isActive(c) && !isOpenChat(c) }]} data-first={i === 0 ? '' : undefined} aria-current={chosen ? 'true' : undefined} onclick={() => open(c)} oncontextmenu={e => menu(e, info.choices(c, false))}>
        <span class={['mark', { unread }]}><Glyph name={listed ? 'hash' : 'lock'} size={listed ? 15 : 14} /></span>
        <span class={['name line', { unread }]}>{c.title}{#if !listed}<span class="unseen">, Only its members see it</span>{/if}{#if c.asks}<small class="line"><b>Asks you:</b> {said(c.asks.title)}</small>{/if}</span>
        {#if unread}<i><span class="unseen">Unread</span></i>{/if}
      </button>
    {/each}
    {#if more > 0 && isActive(group)}<button class="item rest" onclick={() => leave(id => store.browse(id))} aria-haspopup="dialog"><span class="mark"></span>{more} more to join</button>{/if}
  </div>
</Popover>

<style>
  .list { padding: 8px; display: grid; grid-template-columns: minmax(0, 1fr); gap: 2px; max-height: 480px; overflow-y: auto; }
  header { display: flex; align-items: center; gap: 4px; margin-bottom: 4px; }
  .whole { flex: 1; min-width: 0; display: grid; gap: 1px; padding: 4px 12px; border-radius: var(--item); } .whole:hover { background: var(--hover); } .whole b { font-size: var(--t-control); font-weight: 600; } .whole small { font-size: var(--t-second); color: var(--secondary); }
  .plus { width: 28px; height: 28px; flex: none; margin-right: 4px; display: grid; place-items: center; color: var(--secondary); border-radius: 50%; } .plus:hover { background: var(--hover); color: var(--ink); }
  .item { display: flex; align-items: center; gap: 8px; min-height: 28px; padding: 0 12px; border-radius: var(--item); }
  .item:not(.chosen):hover { background: var(--hover); } .rest { font-size: var(--t-control); color: var(--secondary); }
  .over { opacity: 0.55; }
  .mark { width: 20px; flex: none; display: grid; place-items: center; color: var(--secondary); }
  .mark.unread { color: var(--ink); }
  .name { flex: 1; font-size: var(--t-control); color: var(--ink); }
  .name.unread { font-weight: 600; } .name small { display: block; font-size: var(--t-second); font-weight: 400; color: var(--secondary); } .name small b { font-weight: 600; color: var(--ink); } .item:has(small) { min-height: 44px; }
  i { width: 8px; height: 8px; border-radius: 50%; background: var(--accent); flex: none; }
</style>
