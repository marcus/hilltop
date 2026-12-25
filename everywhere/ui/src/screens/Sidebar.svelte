<script lang="ts">
  import { tick, untrack } from 'svelte'
  import { brief, isActive, isUnread, preview } from '../lib/chats'
  import { picture } from '../lib/icons'
  import { info } from '../lib/info.svelte'
  import { people } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import { you } from '../lib/you.svelte'
  import Faces from './Faces.svelte'
  import Glyph from './Glyph.svelte'

  /** Every chat. Beside a chat it can be only their icons. In a narrow window it is all there is, and shows everything. */
  let { alone = false }: { alone?: boolean } = $props()
  const small = $derived(store.collapsed && !alone)
  let rows = $state<HTMLElement>()
  $effect(() => { if (store.selection) rows?.querySelector('[aria-current]')?.scrollIntoView({ block: 'nearest' }) })
  const pinned = $derived(store.chats.filter(c => c.pinned_at).length)
  // At large sizes the time gets a line of its own.
  const large = $derived(Math.sqrt(1.1 ** store.step) > 1.3)

  // Tab goes to one row, and the arrow keys from there to the others.
  let at = $state<string>()
  const stop = $derived(store.chats.some(c => c.id === at) ? at : store.selection)
  const row = (id?: string) => rows?.querySelector<HTMLElement>(`[data-chat="${id}"]`)
  export const focus = () => row(store.selection)?.focus()
  function key(e: KeyboardEvent, c: Chat) {
    if (e.ctrlKey || e.altKey || e.metaKey) return
    const i = store.chats.indexOf(c), n = store.chats.length
    const to = { ArrowDown: i + 1, ArrowUp: i - 1, Home: 0, End: n - 1 }[e.key]
    if (to !== undefined) row(store.chats[Math.min(Math.max(to, 0), n - 1)]!.id)?.focus()
    else if (e.key === 'ContextMenu' || e.key === 'F10' && e.shiftKey) { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); menu(c, r.left + 24, r.bottom - 8, true) }
    else if (e.key === 'Escape' && alone) store.listing = false
    else return
    e.preventDefault(); e.stopPropagation()
  }
  function menu(c: Chat, x: number, y: number, byKeyboard: boolean) { tip = undefined; store.menu = { x, y, items: info.choices(c, byKeyboard) } }
  // A chat that was deleted from here leaves the keyboard on the one that takes its place.
  let on: { id: string; i: number } | undefined
  $effect(() => {
    const all = store.chats
    if (!on || all.some(c => c.id === on!.id)) return
    const next = all[Math.min(on.i, all.length - 1)]?.id
    on = undefined
    untrack(() => void tick().then(() => { if (document.activeElement === document.body) row(next)?.focus() }))
  })

  // The name of an icon shows after a moment, and at once for the keyboard.
  let tip = $state.raw<{ title: string; x: number; y: number }>(), clock = 0
  function name(c: Chat, el: HTMLElement, soon: boolean) {
    clearTimeout(clock)
    if (!small) return
    const show = () => { const r = el.getBoundingClientRect(); tip = { title: c.title, x: r.right + 10, y: r.top + r.height / 2 } }
    if (soon || tip) show(); else clock = window.setTimeout(show, 300)
  }
  const unname = () => { clearTimeout(clock); tip = undefined }
</script>

<svelte:window onblur={unname} />
<nav aria-label="Chats" class={{ small, alone }}>
  <div class="top">
    <button class="you" onclick={() => (you.settings = true)} aria-label="Settings" title="Settings"><img src={picture(store.myIcon, 'person')} alt="" /></button>
    {#if !alone}<button class="round" onclick={() => { unname(); store.collapsed = !store.collapsed; store.keep() }} aria-expanded={!small} aria-label={small ? 'Expand Sidebar' : 'Collapse Sidebar'} title={small ? 'Expand Sidebar' : 'Collapse Sidebar'}><Glyph name="sidebar" /></button>{/if}
    <button class="round" onclick={() => people.begin()} aria-label="New Chat" title="New Chat"><Glyph name="compose" /></button>
  </div>
  {#if !small}<button class="find" onclick={() => (store.jumping = true)} aria-label="Jump to a Chat" title="Jump to a Chat"><Glyph name="search" size={15} /><span>Jump to…</span><kbd>Ctrl K</kbd></button>{/if}
  <div class="rows" bind:this={rows} onscroll={unname}>
    {#each store.chats as chat, i (chat.id)}
      {const unread = $derived(isUnread(chat))}
      <button class={['row', { chosen: chat.id === store.selection && !store.starting, first: i === pinned && i > 0 }]} data-chat={chat.id} tabindex={chat.id === stop ? 0 : -1}
        aria-current={chat.id === store.selection ? 'true' : undefined} aria-label={small ? `${chat.title}. ${preview(chat)}${unread ? '. Unread' : ''}${chat.pinned_at ? '. Pinned' : ''}` : undefined}
        onclick={() => store.show(chat.id)} onkeydown={e => key(e, chat)} oncontextmenu={e => { e.preventDefault(); menu(chat, e.clientX, e.clientY, false) }}
        onfocus={e => { at = chat.id; on = { id: chat.id, i }; if (e.currentTarget.matches(':focus-visible')) name(chat, e.currentTarget, true) }} onblur={() => { on = undefined; at = undefined; unname() }}
        onpointerenter={e => name(chat, e.currentTarget, false)} onpointerleave={unname}>
        <span class={{ over: !isActive(chat) }}><Faces {chat} /></span>
        {#if small}{#if unread}<i></i>{/if}{:else}
          <span class="words">
            <span class="both"><b class="line">{chat.title}</b>{#if chat.pinned_at}<Glyph name="pin" size={11} />{/if}{#if !large}{@render time(chat)}{/if}</span>
            <span class="both"><span class={['last line', { unread }]}>{preview(chat)}</span>{#if unread}<i><span class="unseen">Unread</span></i>{/if}</span>
            {#if large}{@render time(chat)}{/if}
          </span>
        {/if}
      </button>
    {/each}
  </div>
  {#if store.offline.size}<p class="offline" role="status" title={small ? 'Not connected. Trying again…' : undefined}><Glyph name="offline" size={small ? 18 : 15} /><span class={{ unseen: small }}>Not connected. Trying again…</span></p>{/if}
</nav>
{#if tip && small}<div class="tip floats" style:left="{tip.x}px" style:top="{tip.y}px" aria-hidden="true">{tip.title}</div>{/if}

{#snippet time(chat: Chat)}<time>{brief(chat.last_at ?? 0, store.now)}</time>{/snippet}

<style>
  nav { width: 264px; height: 100%; flex: none; display: flex; flex-direction: column; background: var(--sidebar); }
  .top { height: var(--header); flex: none; display: flex; align-items: center; justify-content: flex-end; gap: 8px; padding: 0 12px; }
  .find { flex: none; min-height: 32px; display: flex; align-items: center; gap: 8px; margin: 0 12px 8px; padding: 0 12px; border-radius: var(--pill); background: var(--field); color: var(--secondary); }
  .you { flex: none; margin-right: auto; border-radius: 50%; } .you img { width: 36px; height: 36px; } .you:active { transform: scale(0.96); }
  .find span { flex: 1; }
  .rows { flex: 1; overflow-y: auto; padding: 4px 8px 8px; }
  .row { position: relative; width: 100%; display: flex; align-items: center; gap: 10px; min-height: 60px; padding: 8px 12px; margin-bottom: 2px; border-radius: var(--row); }
  .row:not(.chosen):hover { background: var(--hover); }
  .row:focus-visible { outline-offset: -2px; }
  .first { margin-top: 10px; }
  .over { opacity: 0.55; }
  .words { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
  .both { display: flex; align-items: center; gap: 6px; color: var(--secondary); }
  .both b { flex: 1; font-weight: 600; color: var(--ink); }
  time { font-size: var(--t-detail); color: var(--secondary); }
  .last { flex: 1; font-size: var(--t-second); }
  .unread { font-weight: 600; color: var(--ink); }
  i { width: 8px; height: 8px; border-radius: 50%; background: var(--accent); flex: none; }
  .offline { display: flex; align-items: center; justify-content: center; gap: 6px; padding: 10px; font-size: var(--t-second); color: var(--secondary); }
  .alone { width: 100%; }
  /* Narrower than on the Mac, where the window's own buttons sit above the icons. */
  .small { width: 72px; }
  .small .top { height: auto; flex-direction: column; padding: 10px 0 8px; } .small .you { margin-right: 0; }
  .small .rows { scrollbar-width: none; }
  .small .row { width: 56px; height: 56px; min-height: 0; justify-content: center; padding: 0; margin-bottom: 4px; }
  /* With no pin beside the icons, a line sets the pinned ones apart. */
  .small .first { margin-top: 17px; } .small .first::before { content: ''; position: absolute; left: 14px; top: -11px; width: 28px; height: 1px; background: var(--divider); }
  /* The gap keeps it apart from an icon of the same color. */
  .small i { position: absolute; top: 4px; right: 4px; width: 14px; height: 14px; border: 2px solid var(--sidebar); } .small .chosen i { border-color: var(--selection); }
  .tip { position: fixed; z-index: 8; translate: 0 -50%; max-width: 260px; padding: 7px 12px; font-weight: 500; overflow-wrap: anywhere; pointer-events: none; }
</style>
