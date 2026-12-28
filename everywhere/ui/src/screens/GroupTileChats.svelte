<script lang="ts">
  import { isActive, isUnread } from '../lib/chats'
  import { chatsInGroup, isListed, isOpenChat } from '../lib/groups'
  import { said } from '../lib/markdown'
  import { info } from '../lib/info.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat, ChatGroup } from '../lib/types'
  import Faces from './Faces.svelte'
  import Glyph from './Glyph.svelte'
  import Popover from './Popover.svelte'

  /** The chats of a group, beside its tile in the collapsed sidebar. */
  let { group, anchor, close }: { group: ChatGroup; anchor: HTMLElement; close: () => void } = $props()
  const chats = $derived(chatsInGroup(store.chats, group, store.looking))

  function open(c: Chat) { close(); store.show(c.id); store.asked++ }
  function groupMenu(e: MouseEvent) {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect()
    close()
    store.menu = { x: r.left, y: r.bottom + 4, items: info.groupChoices(group, !e.detail) }
  }
  function chatMenu(e: MouseEvent, c: Chat) {
    e.preventDefault()
    close()
    store.menu = { x: e.clientX, y: e.clientY, items: info.choices(c, false) }
  }
</script>

<Popover {anchor} {close} side="right" width={240} label={group.title}>
  <div class="list">
    <header>
      <h2 class="line">{group.title}</h2>
      <button class="more" onclick={groupMenu} aria-haspopup="menu" aria-label="Options for {group.title}" title="Options for {group.title}"><Glyph name="more" size={16} /></button>
    </header>
    {#each chats as c, i (c.id)}
      {const unread = $derived(isUnread(c))}{const chosen = $derived(c.id === store.selection)}
      <button class={['item', { chosen, over: !isActive(c) && !isOpenChat(c) }]} data-first={i === 0 ? '' : undefined} onclick={() => open(c)} oncontextmenu={e => chatMenu(e, c)}>
        <span class={['mark', { unread }]}>
          {#if c.direct}<Faces chat={c} size={20} />
          {:else}<Glyph name={isListed(c, group) ? 'hash' : 'lock'} size={isListed(c, group) ? 15 : 14} />{/if}
        </span>
        <span class={['name line', { unread }]}>{c.title}{#if c.asks}<small class="line"><b>Asks you:</b> {said(c.asks.title)}</small>{/if}</span>
        {#if unread}<i><span class="unseen">Unread</span></i>{/if}
      </button>
    {/each}
  </div>
</Popover>

<style>
  .list { padding: 8px; display: grid; gap: 2px; max-height: 480px; overflow-y: auto; }
  header { display: flex; align-items: center; gap: 8px; padding: 0 0 2px 12px; }
  h2 { flex: 1; font-size: var(--t-control); font-weight: 600; color: var(--ink); }
  .more { width: 28px; height: 28px; flex: none; display: grid; place-items: center; color: var(--secondary); border-radius: var(--item); }
  .more:hover { background: var(--hover); color: var(--ink); }
  .item { display: flex; align-items: center; gap: 8px; min-height: 28px; padding: 0 12px; border-radius: var(--item); }
  .item:not(.chosen):hover { background: var(--hover); }
  .over { opacity: 0.55; }
  .mark { width: 20px; flex: none; display: grid; place-items: center; color: var(--secondary); }
  .mark.unread { color: var(--ink); }
  .name { flex: 1; font-size: var(--t-control); color: var(--ink); }
  .name.unread { font-weight: 600; } small { display: block; font-size: var(--t-second); font-weight: 400; color: var(--secondary); } small b { font-weight: 600; color: var(--ink); } .item:has(small) { min-height: 44px; }
  i { width: 8px; height: 8px; border-radius: 50%; background: var(--accent); flex: none; }
</style>
