<script lang="ts">
  import { tick } from 'svelte'
  import { closes } from '../lib/back'
  import { quick } from '../lib/emoji'
  import { dims, rises, sheet } from '../lib/sheet'
  import { store, type Item, type Menu } from '../lib/store.svelte'
  import Glyph, { type Symbol } from './Glyph.svelte'

  /** A menu on a phone: the same choices, from the bottom, each as high as a thumb. */
  let { menu }: { menu: Menu } = $props()
  const symbols: Record<string, Symbol> = {
    'Reply in Thread': 'reply', Edit: 'pencil', Copy: 'copy', 'Copy Code': 'code', 'Select Text': 'text', 'Copy Link': 'link', Pass: 'skip', 'Close Question': 'check', 'Close Questions': 'check', Delete: 'trash', Remove: 'trash', 'Cancel Invitation': 'close', 'Remove Marks': 'undo', 'Mark Up': 'markUp', 'Group Reactions': 'smile', 'Make Reaction': 'smile',
    Photos: 'photos', Camera: 'camera', Files: 'file',
    Pin: 'pin', Unpin: 'pin', 'Pin Group': 'pin', 'Unpin Group': 'pin', 'Mark as Read': 'check', 'Mark as Unread': 'dot', 'Chat Info': 'info', 'Group Info': 'info', 'Add People': 'invite', Join: 'plus', 'New Chat': 'compose', 'Browse Chats': 'hash', 'Rename Group': 'pencil', 'Hide Chats': 'hidden', 'Show Chats': 'eye',
    'Leave Chat': 'leave', 'Leave Group': 'leave', 'Delete Chat': 'trash', 'Delete Group': 'trash', Open: 'eye', Share: 'share', 'Save to Downloads': 'save', 'Copy Picture': 'copy',
  }
  /** Some have a name or a number in them. */
  const symbol = (name: string) => symbols[name.replace(/ \d+$/, '')] ?? (name.startsWith('Message ') ? 'chat' : name.startsWith('Remove ') ? 'trash' : undefined)
  // The few emoji people use most stand in a row above everything else, as they do on an iPhone.
  const emoji = $derived(menu.items.find(i => i.items?.[0]?.name === quick[0])?.items)
  // svelte-ignore state_referenced_locally
  let inner = $state.raw<Item | undefined>(menu.items.length === 1 && !emoji ? menu.items[0] : undefined)
  const all = $derived(inner?.items ?? menu.items.filter(i => i.items !== emoji || !emoji)), title = $derived(inner?.items ? inner.name : menu.name)
  const marks = $derived(all.some(i => i.on !== undefined)), drawn = $derived(!marks && all.every(i => symbol(i.name)))
  const close = () => { if (store.menu === menu) store.menu = undefined }
  $effect(() => { if (inner?.items && menu.items.length > 1) return closes(() => (inner = undefined)) })
  function go(item: Item) {
    if (item.items) { inner = item; return }
    close(); void tick().then(() => item.go?.())
  }
</script>

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
<div class="veil behind" transition:dims|global onclick={e => { if (e.target === e.currentTarget) close() }} oncontextmenu={e => e.preventDefault()}>
  <div role="menu" tabindex="-1" aria-label={title ?? 'Choices'} transition:rises|global {@attach el => el.focus({ preventScroll: true })} {@attach sheet(close)} onkeydown={e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close() } }}>
    {#if title}<h2 class="line">{title}</h2>{/if}
    {#if emoji && !inner}
      <div class="emoji">
        {#each emoji as e}<button role="menuitem" class={{ more: e.line }} aria-label={e.line ? 'More Emoji' : `React ${e.name}`} onclick={() => go(e)}>{#if e.line}<Glyph name="smile" size={26} />{:else}{e.name}{/if}</button>{/each}
      </div>
    {/if}
    {#each all as item, i}
      {#if item.line && (i || emoji)}<hr />{/if}
      <button class={['item', { alert: item.alert }]} role={item.on === undefined ? 'menuitem' : 'menuitemcheckbox'} aria-checked={item.on} aria-haspopup={item.items ? 'menu' : undefined} disabled={item.off} onclick={() => go(item)}>
        {#if drawn}<i><Glyph name={symbol(item.name)!} size={20} /></i>{/if}
        <span>{item.name}{#if item.about}<small>{item.about}</small>{/if}</span>
        {#if item.on}<Glyph name="check" size={20} />{:else if item.items}<Glyph name="forward" size={14} />{/if}
      </button>
    {/each}
  </div>
</div>

<style>
  .behind.behind { z-index: 30; }
  h2 { padding: 20px var(--side) 6px; font-size: var(--t-second); font-weight: 500; color: var(--secondary); }
  [role='menu'] > :nth-child(1 of .item) { margin-top: 10px; } h2 + .item { margin-top: 0 !important; }
  .emoji { display: flex; justify-content: space-between; padding: 16px 12px 6px; }
  .emoji button { width: 48px; height: 48px; display: grid; place-items: center; font-size: 28px; line-height: 1; border-radius: 50%; } .emoji .more { color: var(--secondary); }
  button:active { background: var(--control); }
  .item { width: 100%; min-height: 52px; display: flex; align-items: center; gap: 16px; padding: 8px 20px; border-radius: 0; font-size: var(--t-large); }
  .item span { flex: 1; min-width: 0; overflow-wrap: anywhere; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; }
  small { display: block; font-size: var(--t-second); color: var(--secondary); }
  .item > :global(svg) { color: var(--secondary); }
  i { color: var(--secondary); } .alert, .alert i { color: var(--alert); } button:disabled { color: var(--secondary); }
  hr { height: 1px; margin: 6px 20px; border: 0; background: var(--divider); }
</style>
