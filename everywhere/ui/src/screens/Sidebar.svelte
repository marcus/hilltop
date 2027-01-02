<script module lang="ts">
  // The list may only just have come for a search, so what it has answered outlives it.
  let answered = 0
</script>

<script lang="ts">
  import { getAbortSignal, tick, untrack } from 'svelte'
  import { closes } from '../lib/back'
  import { brief, isActive, isUnread, parts, preview, sharePlace } from '../lib/chats'
  import { pulls, type Pull } from '../lib/finger'
  import { said } from '../lib/markdown'
  import { draftPlaces, matching } from '../lib/found'
  import { files } from '../lib/files.svelte'
  import DraftRow from './DraftRow.svelte'
  import { search } from '../lib/found.svelte'
  import { countLine, groupLetters, isGeneral, isListed, isOpenChat, roomsIn, sidebarLines, type ChatLine } from '../lib/groups'
  import { picture } from '../lib/icons'
  import { info } from '../lib/info.svelte'
  import { invitationLine, invitationTitle } from '../lib/invitations'
  import { phone } from '../lib/phone'
  import { room } from '../lib/room.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat, ChatGroup, PersonalInvitation } from '../lib/types'
  import { you } from '../lib/you.svelte'
  import AskRow from './AskRow.svelte'
  import Faces from './Faces.svelte'
  import FoundRow from './FoundRow.svelte'
  import Glyph from './Glyph.svelte'
  import GroupTileChats from './GroupTileChats.svelte'
  import Mark from './Mark.svelte'
  import Popover from './Popover.svelte'
  import Tile from './Tile.svelte'
  import Wordmark from './Wordmark.svelte'

  /** Every group with its chats, and the people you write to. Beside a chat it can be only their icons. In a narrow window it is all there is, and shows everything. */
  let { alone = false, away = false }: { alone?: boolean; away?: boolean } = $props()
  const small = $derived(store.collapsed && !alone && !phone)
  let rows = $state<HTMLElement>()
  // While you search, the row Enter goes to is marked, and not the chat that is open.
  const finds = $derived(!!search.query && !small)
  const searchChats = $derived(search.chats)
  const drafts = $derived(draftPlaces(store.drafts, store.named, files.waiting, id => store.draftChat(id)))
  const missing = $derived([...new Set([...Object.keys(store.drafts), ...Object.keys(files.waiting)].map(p => parts(p)[0]))]
    .filter(id => id !== sharePlace && !store.draftChat(id)).sort().join('/'))
  $effect(() => {
    if (!missing || !store.groups.length) return
    const signal = getAbortSignal()
    untrack(() => void store.findDraftChats(new Set(missing.split('/')), signal))
  })
  let expanded = $state(false)
  $effect(() => { if (small || search.words || !drafts.length) expanded = false })
  function resume(place: string) {
    expanded = false; search.clear(); info.close()
    store.resumeDraft(place)
  }
  const lines = $derived.by((): ChatLine[] => {
    if (finds) return searchChats.map(chat => ({ kind: 'chat', id: chat.id, chat, group: store.groupOf(chat) }))
    const all = sidebarLines(store.groups, store.chats, store.folded, store.selection, store.looking)
    return small ? all.filter(l => ['group', 'person', 'chat'].includes(l.kind)) : all
  })
  // Nothing is chosen in a list that you leave to read.
  const marked = $derived(phone && (alone || finds) ? undefined : finds ? search.pick : store.selection)
  $effect(() => { if (finds ? search.pick : store.selection) rows?.querySelector('[aria-current]')?.scrollIntoView({ block: 'nearest' }) })
  const note = $derived(search.problem || (!search.messages ? '' : !search.messages.length ? searchChats.length ? '' : `Nothing found for “${search.query}”.` : search.more ? 'These are the newest. Add a word to find older ones.' : ''))
  let field = $state<HTMLInputElement>()
  $effect(() => { if (search.asked && search.asked !== answered && field) { answered = search.asked; field.focus(); field.select() } })
  /** The search first. In a narrow window the list is still there for another one. */
  function leave() { if (!alone) search.end(); else if (search.words) { search.clear(); field?.focus() } else if (phone) field?.blur(); else store.listing = false }
  function typing(e: KeyboardEvent) {
    if (e.isComposing || e.ctrlKey || e.altKey || e.metaKey || e.shiftKey) return
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') search.move(e.key === 'ArrowDown' ? 1 : -1)
    else if (e.key === 'Enter') search.open()
    else if (e.key === 'Escape') leave()
    else return
    e.preventDefault(); e.stopPropagation()
  }

  // With no pin symbol on collapsed icons, a short line sets pinned chats apart.
  const firstUnpinned = $derived(small && lines[0]?.kind === 'chat' && lines[0].chat.pinned_at ? lines.find(l => !(l.kind === 'chat' && l.chat.pinned_at))?.id : undefined)
  // So does one for the people below the groups, which have no heading then.
  const firstPerson = $derived(small && lines[0]?.kind !== 'person' ? lines.find(l => l.kind === 'person')?.id : undefined)
  const isApart = (id: string) => id === firstUnpinned || id === firstPerson
  /** A group with one chat stands for that chat. */
  const isHere = (l: ChatLine) => l.kind === 'group' ? !!l.only && l.only.id === marked : l.id === marked
  // At large sizes the time gets a line of its own.
  const large = $derived(phone ? room.scale > 1.45 : Math.sqrt(1.1 ** store.step) > 1.3)

  // Tab goes to one row, and the arrow keys from there to the others.
  let at = $state<string>()
  const ids = $derived(finds ? search.picks : lines.flatMap(l => l.kind === 'people' ? [] : l.id))
  const stop = $derived([at, finds ? marked : lines.find(isHere)?.id].find(id => id && ids.includes(id)) ?? ids[0])
  const row = (id?: string) => rows?.querySelector<HTMLElement>(`[data-row="${id}"]`)
  export const focus = () => row(stop)?.focus()

  function key(e: KeyboardEvent, id: string, line?: ChatLine) {
    if (e.ctrlKey || e.altKey || e.metaKey) return
    const i = ids.indexOf(id), n = ids.length
    const to = { ArrowDown: i + 1, ArrowUp: i - 1, Home: 0, End: n - 1 }[e.key]
    if (to !== undefined) row(ids[Math.min(Math.max(to, 0), n - 1)])?.focus()
    else if (!small && (e.key === 'ArrowLeft' || e.key === 'ArrowRight') && line && line.kind !== 'chat' && line.kind !== 'people' && line.kind !== 'person' && !(line.kind === 'group' && line.only)) {
      const g = line.group, folded = store.folded.has(g.id)
      if (folded === (e.key === 'ArrowRight')) store.toggleGroup(g)
    } else if (line && (e.key === 'ContextMenu' || e.key === 'F10' && e.shiftKey)) {
      const r = (e.currentTarget as HTMLElement).getBoundingClientRect()
      if ('chat' in line) menu(line.chat, r.left + 24, r.bottom - 8, true)
      else if (line.kind !== 'people') groupMenu(line.group, r.left + 24, r.bottom - 8, true)
    } else if (e.key === 'Escape' && (finds || alone)) leave()
    else return
    e.preventDefault(); e.stopPropagation()
  }

  /** What the row that has the keyboard remembers. */
  const comes = (id: string, i: number) => { at = id; on = { id, i } }
  const goes = () => { on = undefined; at = undefined; unname() }
  /** Presses on the name of a group. One with a single chat goes there. */
  function enter(g: ChatGroup, only: Chat | undefined, e: MouseEvent) { if (only) open(only); else info.openGroup(g.id, !e.detail) }
  const under = (e: MouseEvent) => { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); return { x: r.left, y: r.bottom + 4 } }
  const add = (g: ChatGroup, e: MouseEvent) => { store.menu = { ...under(e), name: g.title, items: info.additions(g) } }
  /** Something new: a group, or a chat among people who are together already. */
  function compose(e: MouseEvent) {
    unname()
    const g = store.usualGroup
    if (!g || phone) { store.beginGroup(); return }
    store.menu = { ...under(e), items: [
      { name: 'New Group', about: 'People and the chats they share', go: () => store.beginGroup() },
      { name: `New Chat in ${g.title}`, about: 'With people who are already there', go: () => store.beginStartingIn(g.id) },
    ] }
  }
  /** The keyboard goes to the message box, also when this chat is open already. */
  function open(c: Chat) { if (finds) search.open(c.id); else store.openFromList(c.id) }
  function menu(c: Chat, x: number, y: number, byKeyboard: boolean) { tip = undefined; store.menu = { x, y, name: c.title, items: info.choices(c, byKeyboard) } }
  function groupMenu(g: ChatGroup, x: number, y: number, byKeyboard: boolean) { tip = undefined; store.menu = { x, y, name: g.title, items: info.groupChoices(g, byKeyboard) } }

  // On a phone, what people do most with a chat is one pull away: read or unread to the right, and the pin to the left. One you have left can be deleted there.
  $effect(() => { if (phone && search.words && !away) return closes(() => search.clear(), 0) })
  function pull(el: HTMLElement, way: -1 | 1): Pull | undefined {
    const c = store.chat(el.dataset.chat ?? el.dataset.row), g = el.dataset.chat ? store.groupOf(c) : undefined
    if (!c || finds || isOpenChat(c)) return
    if (g && way < 0) return isActive(g) ? { icon: 'pin', go: () => void store.pinGroup(g.id, !g.pinned_at) } : { icon: 'trash', go: () => void store.forgetGroup(g.id) }
    if (way < 0 && isActive(c)) return { icon: 'pin', go: () => info.pin(c) }
    if (way < 0) return isGeneral(c, store.groupOf(c)) ? undefined : { icon: 'trash', go: () => void store.forget(c.id) }
    return isActive(c) ? { icon: isUnread(c) ? 'check' : 'dot', go: () => store.toggle(c) } : undefined
  }

  // Collapsed group and invitation popovers.
  let openTile = $state<{ group: ChatGroup; anchor: HTMLElement }>()
  let openInvite = $state<{ invitation: PersonalInvitation; anchor: HTMLElement }>()
  $effect(() => { if (!small) { openTile = undefined; openInvite = undefined } })
  $effect(() => { if (openInvite && !store.invitations.some(i => i.id === openInvite!.invitation.id)) openInvite = undefined })

  // A chat that was deleted from here leaves the keyboard on the one that takes its place.
  let on: { id: string; i: number } | undefined
  $effect(() => {
    const all = ids
    if (!on || all.includes(on.id)) return
    const next = all[Math.min(on.i, all.length - 1)]
    on = undefined
    untrack(() => void tick().then(() => { if (document.activeElement === document.body) row(next)?.focus() }))
  })

  // The name of an icon shows after a moment, and at once for the keyboard.
  let tip = $state.raw<{ title: string; x: number; y: number }>(), clock = 0
  function name(title: string, el: HTMLElement, soon: boolean) {
    clearTimeout(clock)
    if (!small) return
    const show = () => { const r = el.getBoundingClientRect(); tip = { title, x: r.right + 10, y: r.top + r.height / 2 } }
    if (soon || tip) show(); else clock = window.setTimeout(show, 300)
  }
  const asksIn = (c: Chat) => `${c.asks!.from.name} asks you: ${said(c.asks!.title)}`
  const unname = () => { clearTimeout(clock); tip = undefined }
</script>

<svelte:window onblur={unname} />
{#snippet find()}
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div class="find" onpointerdown={e => { if (e.target !== field && !(e.target as HTMLElement).closest('button')) { e.preventDefault(); field?.focus() } }}>
      <Glyph name="search" size={phone ? 18 : 15} />
      <input bind:this={field} bind:value={search.words} onkeydown={typing} placeholder="Search" aria-label="Search" role="searchbox" spellcheck="false" autocomplete="off" enterkeyhint="search" aria-controls="rows" aria-activedescendant={finds && search.pick ? 'row-' + search.pick : undefined} />
      {#if search.words}<button onclick={leave} aria-label="Clear Search" title="Clear Search"><Glyph name="clear" size={phone ? 20 : 15} /></button>
      {:else if drafts.length}
        <button class="drafts" aria-expanded={expanded} onclick={() => { expanded = !expanded; if (expanded && rows) rows.scrollTop = 0 }}>Drafts</button>
      {/if}
    </div>
{/snippet}
<nav aria-label="Chats" class={{ small, alone }} inert={away}>
  {#if phone}
    <div class="top"><h1><Mark dark={store.dark} /><Wordmark /></h1><button class="you" onclick={() => (you.settings = true)} aria-label="Settings"><img src={picture(store.myIcon, 'person', store.myPicture, store.dark)} alt="" /></button></div>
  {:else}
  <div class="top">
    <button class="you" onclick={() => (you.settings = true)} aria-label="Settings" title="Settings"><img src={picture(store.myIcon, 'person', store.myPicture, store.dark)} alt="" /></button>
    {#if !alone}<button class="round" onclick={() => { unname(); store.collapsed = !store.collapsed; store.keep() }} aria-expanded={!small} aria-label={small ? 'Expand Sidebar' : 'Collapse Sidebar'} title={small ? 'Expand Sidebar' : 'Collapse Sidebar'}><Glyph name="sidebar" /></button>{/if}
    <button class="round" onclick={compose} aria-haspopup={store.usualGroup ? 'menu' : 'dialog'} aria-label={store.usualGroup ? 'New Group or Chat' : 'New Group'} title={store.usualGroup ? 'New Group or Chat' : 'New Group'}><Glyph name="compose" /></button>
  </div>
  {#if !small}{@render find()}{/if}
  {/if}
  <div class="rows" id="rows" bind:this={rows} onscroll={unname} {@attach phone && pulls('.row, .ghead[data-chat]', pull)}>
    {#if expanded && !finds && !small && drafts.length}
      <h2 class="heading">On this device</h2>
      {#each drafts as draft (draft.place)}
        <button class="row found" onclick={() => resume(draft.place)}><DraftRow {...draft} /></button>
      {/each}
    {/if}
    {#if !finds}
      {#each store.invitations as inv (inv.id)}
        {const title = $derived(invitationTitle(inv))}{const line = $derived(invitationLine(inv))}
        {#if small}
          <button class="row tile" aria-haspopup="dialog" aria-expanded={openInvite?.invitation.id === inv.id}
            aria-label="{title}, {line}"
            onclick={e => { unname(); openTile = undefined; openInvite = openInvite?.invitation.id === inv.id ? undefined : { invitation: inv, anchor: e.currentTarget } }}
            onpointerenter={e => name(`${title}: ${line}`, e.currentTarget, false)} onpointerleave={unname}>
            <span class="letters">{groupLetters(title)}</span>
            <i></i>
          </button>
        {:else}
          <div class="ask-wrap">
            <AskRow
              tile={groupLetters(title)} {title} text={line}
              problem={store.invitationProblem?.id === inv.id ? store.invitationProblem.why : undefined}
              yes={store.accepting === inv.id ? 'Joining…' : 'Join'} no="Ignore" busy={!!store.accepting}
              onyes={() => void store.acceptInvitation(inv.id, you.account.username)}
              onno={() => void store.ignoreInvitation(inv.id)}
            />
          </div>
        {/if}
      {/each}
      {#if you.asksAboutInvitations && !small}
        <div class="ask-wrap">
          <AskRow
            tile="@" title="Open to Invitations?"
            text="People who know @{you.account.username ?? ''} could invite you to a group."
            problem={you.problem && !you.open ? you.problem : undefined}
            yes="Turn On" no="No Thanks"
            onyes={() => void you.setOpenToInvitations(true)}
            onno={() => void you.setOpenToInvitations(false)}
          />
        </div>
      {/if}
    {/if}
    {#if finds && searchChats.length}<h2>Chats</h2>{/if}
    {#each lines as line, i (line.id)}
      {#if line.kind === 'people'}<h2 class="heading">People</h2>
      {:else if line.kind === 'group'}
        {const g = $derived(line.group)}{const only = $derived(line.only)}{const here = $derived(isHere(line))}
        {#if small}
          {const rooms = $derived(only ? [only] : roomsIn(store.chats, g, store.looking))}
          {const chosen = $derived(rooms.some(c => c.id === marked))}{const unread = $derived(rooms.some(c => isUnread(c) && !c.pinned_at))}
          <button class={['row', 'tile', { chosen, first: isApart(line.id) }]} id="row-{line.id}" data-row={line.id} tabindex={line.id === stop ? 0 : -1}
            aria-current={chosen ? 'true' : undefined} aria-haspopup={only ? undefined : 'dialog'} aria-expanded={only ? undefined : openTile?.group.id === g.id}
            aria-label="{g.title}{only?.asks ? `. ${asksIn(only)}` : ''}{unread ? '. Unread' : ''}"
            onclick={e => { unname(); if (only) open(only); else openTile = openTile?.group.id === g.id ? undefined : { group: g, anchor: e.currentTarget } }}
            onkeydown={e => key(e, line.id, line)} oncontextmenu={e => { e.preventDefault(); groupMenu(g, e.clientX, e.clientY, false) }}
            onfocus={e => { comes(line.id, i); if (e.currentTarget.matches(':focus-visible')) name(g.title, e.currentTarget, true) }} onblur={goes}
            onpointerenter={e => name(only?.asks ? `${g.title}: ${asksIn(only)}` : g.title, e.currentTarget, false)} onpointerleave={unname}>
            <span class={{ over: !isActive(g) }}><Tile group={g} size={40} /></span>
            {#if unread}<i></i>{/if}
          </button>
        {:else}
          {const unread = $derived(!!only && isUnread(only))}
          <!-- svelte-ignore a11y_no_static_element_interactions -->
          <div class={['ghead', { chosen: here, topgap: i > 0 || store.invitations.length || you.asksAboutInvitations }]} data-chat={only?.id} oncontextmenu={e => { e.preventDefault(); groupMenu(g, e.clientX, e.clientY, false) }}>
            <button class={['whole', { over: !isActive(g) }]} id="row-{line.id}" data-row={line.id} tabindex={line.id === stop ? 0 : -1} aria-current={here ? 'true' : undefined} title={only ? undefined : `People and chats in ${g.title}`}
              onclick={e => enter(g, only, e)} onkeydown={e => key(e, line.id, line)} onfocus={() => comes(line.id, i)} onblur={goes}>
              <Tile group={g} size={phone ? 40 : 30} />
              <span class="both-lines"><b class="line">{g.title}</b><span class="last line">{#if only?.asks}{@render asks(only)}{:else}{countLine(g.members)}{/if}</span></span>
              {#if unread}<i><span class="unseen">Unread</span></i>{/if}
              {#if g.pinned_at}<span class="pin"><Glyph name="pin" size={11} /><span class="unseen">Pinned</span></span>{/if}
            </button>
            {#if isActive(g)}<button class="plus" tabindex="-1" onclick={e => add(g, e)} aria-haspopup="menu" aria-label="Add to {g.title}" title="Add to {g.title}"><Glyph name="plus" size={phone ? 20 : 16} /></button>{/if}
          </div>
        {/if}
      {:else if line.kind === 'folded' || line.kind === 'joinable'}
        {const g = $derived(line.group)}{const folded = $derived(line.kind === 'folded')}
        <button class="row grouped rest" id="row-{line.id}" data-row={line.id} tabindex={line.id === stop ? 0 : -1} aria-label={folded ? `Show ${line.count} more ${line.count === 1 ? 'chat' : 'chats'} in ${g.title}` : `${line.count} more to join in ${g.title}`} aria-haspopup={folded ? undefined : 'dialog'}
          onclick={() => folded ? store.toggleGroup(g) : store.browse(g.id)} onkeydown={e => key(e, line.id, line)} oncontextmenu={e => { e.preventDefault(); groupMenu(g, e.clientX, e.clientY, false) }} onfocus={() => comes(line.id, i)} onblur={goes}>
          <span class="mark"></span><span class="gname line">{folded ? `${line.count} more ${line.count === 1 ? 'chat' : 'chats'}` : `${line.count} more to join`}</span>
        </button>
      {:else if line.kind === 'inGroup' || line.kind === 'person' && !small}
        {const chat = $derived(line.chat)}{const unread = $derived(isUnread(chat))}{const person = $derived(line.kind === 'person')}{const g = $derived(line.group)}{const listed = $derived(isListed(chat, g))}
        <button class={['row', 'grouped', { person, asks: chat.asks, chosen: chat.id === marked, over: !isActive(chat) && !isOpenChat(chat) }]} id="row-{chat.id}" data-row={chat.id} tabindex={chat.id === stop ? 0 : -1}
          aria-current={chat.id === marked ? 'true' : undefined}
          aria-label="{chat.title}{g ? `, ${g.title}` : ''}{person || listed ? '' : ', Only its members see it'}{unread ? ', Unread' : ''}{chat.asks ? `, ${asksIn(chat)}` : ''}"
          onclick={() => open(chat)} onkeydown={e => key(e, chat.id, line)} oncontextmenu={e => { e.preventDefault(); menu(chat, e.clientX, e.clientY, false) }} onfocus={() => comes(chat.id, i)} onblur={goes}>
          <span class={['mark', { unread }]}>{#if person}<Faces {chat} size={phone ? 34 : 22} />{:else}<Glyph name={listed ? 'hash' : 'lock'} size={listed ? 15 : 14} />{/if}</span>
          <span class="both-lines"><span class="title-wrap"><span class={['gname line', { unread }]}>{chat.title}</span>{#if person && g}<span class="of line">{g.title}</span>{/if}</span>{#if chat.asks}<span class="last line">{@render asks(chat)}</span>{/if}</span>
          {#if unread}<i><span class="unseen">Unread</span></i>{/if}
        </button>
      {:else if 'chat' in line}
        {const chat = $derived(line.chat)}{const unread = $derived(isUnread(chat))}{const alone = $derived(line.group?.alone ? line.group : undefined)}
        {const who = $derived(finds ? matching(chat, search.query, store.groupTitle(chat))?.join(', ') || undefined : undefined)}
        <button class={['row', { chosen: chat.id === marked, first: isApart(line.id) }]} id="row-{chat.id}" data-row={chat.id} tabindex={chat.id === stop ? 0 : -1}
          aria-current={chat.id === marked ? 'true' : undefined} aria-label={small ? `${chat.title}. ${chat.asks ? asksIn(chat) : preview(chat)}${unread ? '. Unread' : ''}${chat.pinned_at ? '. Pinned' : ''}` : undefined}
          onclick={() => open(chat)} onkeydown={e => key(e, chat.id, line)} oncontextmenu={e => { e.preventDefault(); menu(chat, e.clientX, e.clientY, false) }}
          onfocus={e => { comes(chat.id, i); if (finds) search.choose(chat.id); if (e.currentTarget.matches(':focus-visible')) name(chat.title, e.currentTarget, true) }} onblur={goes}
          onpointerenter={e => name(chat.asks ? `${chat.title}: ${asksIn(chat)}` : chat.title, e.currentTarget, false)} onpointerleave={unname}>
          <span class={{ over: !isActive(chat) }}>{#if alone}<Tile group={alone} size={phone ? 50 : 40} />{:else}<Faces {chat} size={phone ? 52 : 42} />{/if}</span>
          {#if small}{#if unread}<i></i>{/if}{:else}
            <span class="words">
              <span class="both">
                <span class="title-wrap"><b class="line">{chat.title}</b>{#if line.group && !alone}<span class="of line">{line.group.title}</span>{/if}</span>
                {#if chat.pinned_at}<Glyph name="pin" size={11} />{/if}{#if !large}{@render time(chat)}{/if}
              </span>
              <span class="both">{#if chat.asks && !finds}<span class="last line">{@render asks(chat)}</span>{:else}<span class={['last line', { unread }]}>{who ?? preview(chat)}</span>{/if}{#if unread}<i><span class="unseen">Unread</span></i>{/if}</span>
              {#if large}{@render time(chat)}{/if}
            </span>
          {/if}
        </button>
      {/if}
    {/each}
    {#if finds}
      {#if search.messages?.length}<h2>Messages</h2>{/if}
      {#each search.messages ?? [] as found (found.id)}
        {const c = $derived(store.chat(found.chat))}
        {#if c}
          <button class={['row', 'found', { chosen: found.id === marked }]} id="row-{found.id}" data-row={found.id} tabindex={found.id === stop ? 0 : -1} aria-current={found.id === marked ? 'true' : undefined}
            onclick={() => search.open(found.id)} onkeydown={e => key(e, found.id)} onfocus={() => { at = found.id; search.choose(found.id) }} onblur={() => (at = undefined)}>
            <FoundRow {found} chat={c} group={store.groupTitle(c)} stacks={large} />
          </button>
        {/if}
      {/each}
      {#if note}<p class="note" role="status">{note}</p>{/if}
    {/if}
  </div>
  {#if store.offline.size}<p class="offline" role="status" title={small ? 'Not connected. Trying again…' : undefined}><Glyph name="offline" size={small ? 18 : 15} /><span class={{ unseen: small }}>Not connected. Trying again…</span></p>{/if}
  {#if store.update.state === 'ready'}
    {#if small}<button class="round again" onclick={() => void store.restartToUpdate()} aria-label="Restart to Update Hilltop" title="Restart to Update Hilltop"><Glyph name="again" /></button>
    {:else}<p class="update"><span>Update ready</span><button class="act" onclick={() => void store.restartToUpdate()} aria-label="Restart to update Hilltop">Restart</button></p>{/if}
  {/if}
  {#if phone}<div class="dock">{@render find()}<button class="round" onclick={compose} aria-label="New Group"><Glyph name="compose" size={22} /></button></div>{/if}
</nav>
{#if tip && small && !openTile && !openInvite}<div class="tip floats" style:left="{tip.x}px" style:top="{tip.y}px" aria-hidden="true">{tip.title}</div>{/if}
{#if openTile && small}<GroupTileChats group={openTile.group} anchor={openTile.anchor} close={() => (openTile = undefined)} />{/if}
{#if openInvite && small}
  {const inv = $derived(openInvite.invitation)}{const title = $derived(invitationTitle(inv))}
  <Popover anchor={openInvite.anchor} close={() => (openInvite = undefined)} label={title} width={264} side="right">
    <div class="ask-pop">
      <AskRow
        tile={groupLetters(title)} {title} text={invitationLine(inv)}
        problem={store.invitationProblem?.id === inv.id ? store.invitationProblem.why : undefined}
        yes={store.accepting === inv.id ? 'Joining…' : 'Join'} no="Ignore" busy={!!store.accepting}
        onyes={() => void store.acceptInvitation(inv.id, you.account.username)}
        onno={() => { openInvite = undefined; void store.ignoreInvitation(inv.id) }}
      />
    </div>
  </Popover>
{/if}

{#snippet asks(chat: Chat)}<b class="asked">Asks you:</b> {said(chat.asks!.title)}{/snippet}
{#snippet time(chat: Chat)}<time>{brief(chat.last_at ?? 0, store.now)}</time>{/snippet}

<style>
  nav { width: 264px; height: 100%; flex: none; display: flex; flex-direction: column; background: var(--sidebar); }
  .update { flex: none; display: flex; align-items: center; justify-content: space-between; padding: 10px 12px 10px 18px; font-size: var(--t-second); } .again { margin: 0 auto 12px; }
  .top { height: var(--header); flex: none; display: flex; align-items: center; justify-content: flex-end; gap: 8px; padding: 0 12px; }
  .find { flex: none; min-height: 32px; display: flex; align-items: center; gap: 8px; margin: 0 12px 8px; padding: 0 12px; border-radius: var(--pill); background: var(--field); color: var(--secondary); }
  .you { flex: none; margin-right: auto; border-radius: 50%; } .you img { width: 36px; height: 36px; } .you:active { transform: scale(0.96); }
  .find button.drafts { width: auto; margin-right: 0; padding: 0 4px; color: var(--accent); font-size: var(--t-control); font-weight: 500; }
  .find:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  .find input { flex: 1; min-width: 0; height: 32px; color: var(--ink); user-select: text; -webkit-user-select: text; }
  .find button { width: 24px; height: 24px; flex: none; margin-right: -4px; display: grid; place-items: center; } .find button:hover { color: var(--ink); }
  h2 { padding: 8px 12px 2px; font-size: var(--t-detail); font-weight: 500; color: var(--secondary); }
  .note { padding: 16px 12px; text-align: center; font-size: var(--t-second); color: var(--secondary); overflow-wrap: anywhere; }
  .rows { flex: 1; overflow-y: auto; padding: 4px 8px 8px; }
  .ask-wrap { padding: 8px 12px; }
  .ask-pop { padding: 16px; }

  .heading { padding: 16px 12px 4px; font-weight: 600; }

  /* A group: its letters, its name and who is in it, and a plus to add to it. */
  .ghead { position: relative; display: flex; align-items: center; min-height: 42px; margin-bottom: 2px; border-radius: var(--row); } .ghead.topgap { margin-top: 12px; }
  .ghead:not(.chosen):hover { background: var(--hover); }
  .whole { flex: 1; min-width: 0; align-self: stretch; display: flex; align-items: center; gap: 10px; padding: 4px 4px 4px 8px; border-radius: var(--row); } .whole:focus-visible { outline-offset: -2px; }
  .whole b { font-size: var(--t-control); font-weight: 600; color: var(--ink); } .whole .last { color: var(--secondary); } .pin { flex: none; color: var(--secondary); }
  .plus { width: 28px; height: 28px; flex: none; margin-right: 6px; display: grid; place-items: center; color: var(--secondary); border-radius: 50%; } .plus:hover { background: var(--hover); color: var(--ink); }

  .row { position: relative; width: 100%; display: flex; align-items: center; gap: 10px; min-height: 60px; padding: 8px 12px; margin-bottom: 2px; border-radius: var(--row); }
  .row.grouped { min-height: 28px; padding: 0 12px; gap: 8px; }
  .row.person { min-height: 32px; } .rest .gname { color: var(--secondary); }
  .alone .row.grouped { min-height: 38px; }
  .found { align-items: flex-start; min-height: 0; }
  .row:not(.chosen):hover { background: var(--hover); }
  .row:focus-visible { outline-offset: -2px; }
  .over { opacity: 0.55; }
  .mark { width: 20px; flex: none; display: grid; place-items: center; color: var(--secondary); }
  .mark.unread { color: var(--ink); }
  .gname { font-size: var(--t-control); color: var(--ink); }
  .gname.unread { font-weight: 600; }
  /* A question waits here, so it has a line of its own. */
  .row.asks { min-height: 44px; padding: 5px 12px; }
  .both-lines { flex: 1; min-width: 0; display: grid; gap: 1px; } .both-lines .last { color: var(--secondary); } .asked { font-weight: 600; color: var(--ink); }

  .words { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
  .both { display: flex; align-items: baseline; gap: 6px; color: var(--secondary); }
  .title-wrap { flex: 1; min-width: 0; display: flex; align-items: baseline; gap: 6px; }
  .title-wrap b { flex: 0 1 auto; font-weight: 600; color: var(--ink); }
  .of { flex: 0 1 auto; font-size: var(--t-second); color: var(--secondary); }
  time { flex: none; font-size: var(--t-detail); color: var(--secondary); }
  .last { flex: 1; font-size: var(--t-second); }
  .unread { font-weight: 600; color: var(--ink); }
  i { width: 8px; height: 8px; border-radius: 50%; background: var(--accent); flex: none; }
  .offline { display: flex; align-items: center; justify-content: center; gap: 6px; padding: 10px; font-size: var(--t-second); color: var(--secondary); }
  .alone { width: 100%; }

  /* A phone: a large title, and what you reach for at the bottom, above the keyboard. */
  :global(.phone) {
    nav { width: min(360px, 40%); background: var(--sidebar); } .alone { width: 100%; background: var(--page); }
    .top { height: var(--header); padding: var(--safe-top) 8px 0 var(--side); } h1 { flex: 1; display: flex; align-items: center; gap: 0.26em; font-size: var(--t-screen); } h1 :global(svg) { height: 1em; flex: none; } h1 :global(.word) { height: 1.18em; }
    .you { width: 48px; height: 48px; display: grid; place-items: center; }
    .rows { padding: 4px 8px 12px; touch-action: pan-y; overscroll-behavior: contain; }
    .dock { flex: none; display: flex; align-items: center; gap: 8px; padding: 8px var(--side) calc(8px + var(--foot)); }
    .find { flex: 1; min-width: 0; min-height: 48px; background: var(--control); margin: 0; padding: 0 16px; }
    .find input, .find button { height: 48px; }
    .find button:not(.drafts) { width: 48px; margin-right: -14px; }
    .row { min-height: 76px; gap: 14px; padding: 10px 8px; } .row:active { background: var(--hover); }
    .both { align-items: flex-start; } .title-wrap b { font-size: var(--t-large); } .both > :global(svg) { margin-top: 5px; } time { margin-top: 3px; }
    .last { white-space: normal; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; } i { width: 10px; height: 10px; margin-top: 6px; }
    .ghead { min-height: 56px; } .ghead.topgap { margin-top: 14px; } .whole { gap: 12px; padding: 6px 4px 6px 8px; } .whole b { font-size: var(--t-large); } .plus { width: 48px; height: 48px; margin: 0; } .ghead i { margin: 0; }
    .row.grouped.asks { padding-block: 8px; } .row.grouped { min-height: 48px; gap: 12px; padding: 0 19px 0 8px; } .grouped i { margin-top: 0; } .grouped .mark { width: 40px; } .grouped .title-wrap { align-items: baseline; } .grouped .last { display: block; white-space: nowrap; } .found { min-height: 0; }
    .ask-wrap { padding: 8px; } h2 { padding: 12px 8px 4px; font-size: var(--t-second); }
  }

  /* Narrower than on the Mac, where the window's own buttons sit above the icons. */
  .small { width: 72px; }
  .small .top { height: auto; flex-direction: column; padding: 10px 0 8px; } .small .you { margin-right: 0; }
  .small .rows { scrollbar-width: none; }
  .small .row { width: 56px; height: 56px; min-height: 0; justify-content: center; padding: 0; margin-bottom: 4px; }
  .letters { width: 40px; height: 40px; display: grid; place-items: center; border-radius: calc(11px * var(--round)); background: var(--control); font-size: var(--t-title); font-weight: 600; color: var(--ink); letter-spacing: -0.02em; }
  /* A line sets pinned chats and people apart. */
  .small .first { margin-top: 17px; } .small .first::before { content: ''; position: absolute; left: 14px; top: -11px; width: 28px; height: 1px; background: var(--divider); }
  /* The gap keeps it apart from an icon of the same color. */
  .small i { position: absolute; top: 4px; right: 4px; width: 14px; height: 14px; border: 2px solid var(--sidebar); } .small .chosen i { border-color: var(--selection); }
  .tip { position: fixed; z-index: 8; translate: 0 -50%; max-width: 260px; padding: 7px 12px; font-weight: 500; overflow-wrap: anywhere; pointer-events: none; }
</style>
