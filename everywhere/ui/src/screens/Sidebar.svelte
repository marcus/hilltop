<script module lang="ts">
  // The list may only just have come for a search, so what it has answered outlives it.
  let answered = 0
</script>

<script lang="ts">
  import { tick, untrack } from 'svelte'
  import { brief, isActive, isUnread, preview } from '../lib/chats'
  import { matching } from '../lib/found'
  import { search } from '../lib/found.svelte'
  import { picture } from '../lib/icons'
  import { info } from '../lib/info.svelte'
  import { people } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import { you } from '../lib/you.svelte'
  import Faces from './Faces.svelte'
  import FoundRow from './FoundRow.svelte'
  import Glyph from './Glyph.svelte'

  /** Every chat. Beside a chat it can be only their icons. In a narrow window it is all there is, and shows everything. */
  let { alone = false }: { alone?: boolean } = $props()
  const small = $derived(store.collapsed && !alone)
  let rows = $state<HTMLElement>()
  // While you search, the row Enter goes to is marked, and not the chat that is open.
  const finds = $derived(!!search.query && !small), chats = $derived(finds ? search.chats : store.chats), marked = $derived(finds ? search.pick : store.starting ? undefined : store.selection)
  $effect(() => { if (finds ? search.pick : store.selection) rows?.querySelector('[aria-current]')?.scrollIntoView({ block: 'nearest' }) })
  const note = $derived(search.problem || (!search.messages ? '' : !search.messages.length ? chats.length ? '' : `Nothing found for “${search.query}”.` : search.more ? 'These are the newest. Add a word to find older ones.' : ''))
  let field = $state<HTMLInputElement>()
  $effect(() => { if (search.asked && search.asked !== answered && field) { answered = search.asked; field.focus(); field.select() } })
  /** The search first. In a narrow window the list is still there for another one. */
  function leave() { if (!alone) search.end(); else if (search.words) { search.clear(); field?.focus() } else store.listing = false }
  function typing(e: KeyboardEvent) {
    if (e.isComposing || e.ctrlKey || e.altKey || e.metaKey || e.shiftKey) return
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') search.move(e.key === 'ArrowDown' ? 1 : -1)
    else if (e.key === 'Enter') search.open()
    else if (e.key === 'Escape') leave()
    else return
    e.preventDefault(); e.stopPropagation()
  }
  const pinned = $derived(chats.filter(c => c.pinned_at).length)
  // At large sizes the time gets a line of its own.
  const large = $derived(Math.sqrt(1.1 ** store.step) > 1.3)

  // Tab goes to one row, and the arrow keys from there to the others.
  let at = $state<string>()
  const ids = $derived(finds ? search.picks : store.chats.map(c => c.id)), stop = $derived([at, marked].find(id => id && ids.includes(id)) ?? ids[0])
  const row = (id?: string) => rows?.querySelector<HTMLElement>(`[data-row="${id}"]`)
  export const focus = () => row(stop)?.focus()
  function key(e: KeyboardEvent, id: string, c?: Chat) {
    if (e.ctrlKey || e.altKey || e.metaKey) return
    const i = ids.indexOf(id), n = ids.length
    const to = { ArrowDown: i + 1, ArrowUp: i - 1, Home: 0, End: n - 1 }[e.key]
    if (to !== undefined) row(ids[Math.min(Math.max(to, 0), n - 1)])?.focus()
    else if (c && (e.key === 'ContextMenu' || e.key === 'F10' && e.shiftKey)) { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); menu(c, r.left + 24, r.bottom - 8, true) }
    else if (e.key === 'Escape' && (finds || alone)) leave()
    else return
    e.preventDefault(); e.stopPropagation()
  }
  /** The keyboard goes to the message box, also when this chat is open already. */
  function open(c: Chat) { if (finds) search.open(c.id); else { store.show(c.id); store.asked++ } }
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
  {#if !small}
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div class="find" onpointerdown={e => { if (e.target !== field && !(e.target as HTMLElement).closest('button')) { e.preventDefault(); field?.focus() } }}>
      <Glyph name="search" size={15} />
      <input bind:this={field} bind:value={search.words} onkeydown={typing} placeholder="Search" aria-label="Search" role="searchbox" spellcheck="false" autocomplete="off" aria-controls="rows" aria-activedescendant={finds && search.pick ? 'row-' + search.pick : undefined} />
      {#if search.words}<button onclick={leave} aria-label="Clear Search" title="Clear Search"><Glyph name="clear" size={15} /></button>{/if}
    </div>
  {/if}
  <div class="rows" id="rows" bind:this={rows} onscroll={unname}>
    {#if finds && chats.length}<h2>Chats</h2>{/if}
    {#each chats as chat, i (chat.id)}
      {const unread = $derived(isUnread(chat))}
      {const who = $derived(finds ? matching(chat, search.query)?.join(', ') || undefined : undefined)}
      <button class={['row', { chosen: chat.id === marked, first: !finds && i === pinned && i > 0 }]} id="row-{chat.id}" data-row={chat.id} tabindex={chat.id === stop ? 0 : -1}
        aria-current={chat.id === marked ? 'true' : undefined} aria-label={small ? `${chat.title}. ${preview(chat)}${unread ? '. Unread' : ''}${chat.pinned_at ? '. Pinned' : ''}` : undefined}
        onclick={() => open(chat)} onkeydown={e => key(e, chat.id, chat)} oncontextmenu={e => { e.preventDefault(); menu(chat, e.clientX, e.clientY, false) }}
        onfocus={e => { at = chat.id; on = { id: chat.id, i }; if (finds) search.choose(chat.id); if (e.currentTarget.matches(':focus-visible')) name(chat, e.currentTarget, true) }} onblur={() => { on = undefined; at = undefined; unname() }}
        onpointerenter={e => name(chat, e.currentTarget, false)} onpointerleave={unname}>
        <span class={{ over: !isActive(chat) }}><Faces {chat} /></span>
        {#if small}{#if unread}<i></i>{/if}{:else}
          <span class="words">
            <span class="both"><b class="line">{chat.title}</b>{#if chat.pinned_at}<Glyph name="pin" size={11} />{/if}{#if !large}{@render time(chat)}{/if}</span>
            <span class="both"><span class={['last line', { unread }]}>{who ?? preview(chat)}</span>{#if unread}<i><span class="unseen">Unread</span></i>{/if}</span>
            {#if large}{@render time(chat)}{/if}
          </span>
        {/if}
      </button>
    {/each}
    {#if finds}
      {#if search.messages?.length}<h2>Messages</h2>{/if}
      {#each search.messages ?? [] as found (found.id)}
        <button class={['row', 'found', { chosen: found.id === marked }]} id="row-{found.id}" data-row={found.id} tabindex={found.id === stop ? 0 : -1} aria-current={found.id === marked ? 'true' : undefined}
          onclick={() => search.open(found.id)} onkeydown={e => key(e, found.id)} onfocus={() => { at = found.id; search.choose(found.id) }} onblur={() => (at = undefined)}>
          <FoundRow {found} chat={store.chats.find(c => c.id === found.chat)!} stacks={large} />
        </button>
      {/each}
      {#if note}<p class="note" role="status">{note}</p>{/if}
    {/if}
  </div>
  {#if store.offline.size}<p class="offline" role="status" title={small ? 'Not connected. Trying again…' : undefined}><Glyph name="offline" size={small ? 18 : 15} /><span class={{ unseen: small }}>Not connected. Trying again…</span></p>{/if}
  {#if store.update.state === 'ready'}
    {#if small}<button class="round again" onclick={() => void store.restartToUpdate()} aria-label="Restart to Update Hilltop" title="Restart to Update Hilltop"><Glyph name="again" /></button>
    {:else}<p class="update"><span>Update ready</span><button class="act" onclick={() => void store.restartToUpdate()} aria-label="Restart to update Hilltop">Restart</button></p>{/if}
  {/if}
</nav>
{#if tip && small}<div class="tip floats" style:left="{tip.x}px" style:top="{tip.y}px" aria-hidden="true">{tip.title}</div>{/if}

{#snippet time(chat: Chat)}<time>{brief(chat.last_at ?? 0, store.now)}</time>{/snippet}

<style>
  nav { width: 264px; height: 100%; flex: none; display: flex; flex-direction: column; background: var(--sidebar); }
  .update { flex: none; display: flex; align-items: center; justify-content: space-between; padding: 10px 12px 10px 18px; font-size: var(--t-second); } .again { margin: 0 auto 12px; }
  .top { height: var(--header); flex: none; display: flex; align-items: center; justify-content: flex-end; gap: 8px; padding: 0 12px; }
  .find { flex: none; min-height: 32px; display: flex; align-items: center; gap: 8px; margin: 0 12px 8px; padding: 0 12px; border-radius: var(--pill); background: var(--field); color: var(--secondary); }
  .you { flex: none; margin-right: auto; border-radius: 50%; } .you img { width: 36px; height: 36px; } .you:active { transform: scale(0.96); }
  .find:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  .find input { flex: 1; min-width: 0; height: 32px; color: var(--ink); user-select: text; -webkit-user-select: text; }
  .find button { width: 24px; height: 24px; flex: none; margin-right: -4px; display: grid; place-items: center; } .find button:hover { color: var(--ink); }
  h2 { padding: 8px 12px 2px; font-size: var(--t-detail); font-weight: 500; color: var(--secondary); }
  .note { padding: 16px 12px; text-align: center; font-size: var(--t-second); color: var(--secondary); overflow-wrap: anywhere; }
  .rows { flex: 1; overflow-y: auto; padding: 4px 8px 8px; }
  .row { position: relative; width: 100%; display: flex; align-items: center; gap: 10px; min-height: 60px; padding: 8px 12px; margin-bottom: 2px; border-radius: var(--row); }
  .found { align-items: flex-start; min-height: 0; }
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
