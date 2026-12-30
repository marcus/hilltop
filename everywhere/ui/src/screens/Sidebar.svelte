<script module lang="ts">
  // The list may only just have come for a search, so what it has answered outlives it.
  let answered = 0
</script>

<script lang="ts">
  import { tick, untrack } from 'svelte'
  import { closes } from '../lib/back'
  import { brief, isActive, isUnread, preview } from '../lib/chats'
  import { pulls, type Pull } from '../lib/finger'
  import { said } from '../lib/markdown'
  import { matching } from '../lib/found'
  import { search } from '../lib/found.svelte'
  import { chatsInGroup, groupLetters, isGeneral, isListed, isOpenChat, isUnlisted, sidebarLines, type ChatLine } from '../lib/groups'
  import { picture } from '../lib/icons'
  import { info } from '../lib/info.svelte'
  import { invitationLine, invitationTitle } from '../lib/invitations'
  import { people } from '../lib/people.svelte'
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
  import Popover from './Popover.svelte'

  /** Every chat and group. Beside a chat it can be only their icons. In a narrow window it is all there is, and shows everything. */
  let { alone = false, away = false }: { alone?: boolean; away?: boolean } = $props()
  const small = $derived(store.collapsed && !alone && !phone)
  let rows = $state<HTMLElement>()
  // While you search, the row Enter goes to is marked, and not the chat that is open.
  const finds = $derived(!!search.query && !small)
  const searchChats = $derived(search.chats)
  const lines = $derived.by((): ChatLine[] => {
    if (finds) return searchChats.map(chat => ({ kind: 'chat', id: chat.id, chat, group: store.groupOf(chat) }))
    const all = sidebarLines(store.groups, store.chats, store.folded, store.selection, store.looking)
    return small ? all.filter(l => l.kind !== 'inGroup') : all
  })
  // Nothing is chosen in a list that you leave to read.
  const marked = $derived(phone && (alone || finds) ? undefined : finds ? search.pick : store.starting ? undefined : store.selection)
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
  // Those by themselves keep a little away from the last group.
  const firstLoose = $derived.by(() => {
    if (small || finds) return undefined
    for (let i = 1; i < lines.length; i++) if (lines[i]!.kind === 'chat' && lines[i - 1]!.kind !== 'chat') return lines[i]!.id
  })
  // At large sizes the time gets a line of its own.
  const large = $derived(phone ? room.scale > 1.45 : Math.sqrt(1.1 ** store.step) > 1.3)

  // Tab goes to one row, and the arrow keys from there to the others.
  let at = $state<string>()
  const ids = $derived(finds ? search.picks : lines.map(l => l.id))
  const stop = $derived([at, marked].find(id => id && ids.includes(id)) ?? ids[0])
  const row = (id?: string) => rows?.querySelector<HTMLElement>(`[data-row="${id}"]`)
  export const focus = () => row(stop)?.focus()

  function key(e: KeyboardEvent, id: string, line?: ChatLine) {
    if (e.ctrlKey || e.altKey || e.metaKey) return
    const i = ids.indexOf(id), n = ids.length
    const to = { ArrowDown: i + 1, ArrowUp: i - 1, Home: 0, End: n - 1 }[e.key]
    if (to !== undefined) row(ids[Math.min(Math.max(to, 0), n - 1)])?.focus()
    else if (!small && (e.key === 'ArrowLeft' || e.key === 'ArrowRight') && line && (line.kind === 'group' || line.kind === 'inGroup')) {
      const g = line.group, folded = store.folded.has(g.id)
      if (folded === (e.key === 'ArrowRight')) store.toggleGroup(g)
    } else if (line && (e.key === 'ContextMenu' || e.key === 'F10' && e.shiftKey)) {
      const r = (e.currentTarget as HTMLElement).getBoundingClientRect()
      if (line.kind === 'group') groupMenu(line.group, r.left + 24, r.bottom - 8, true)
      else menu(line.chat, r.left + 24, r.bottom - 8, true)
    } else if (e.key === 'Escape' && (finds || alone)) leave()
    else return
    e.preventDefault(); e.stopPropagation()
  }

  /** The keyboard goes to the message box, also when this chat is open already. */
  function open(c: Chat) { if (finds) search.open(c.id); else store.openFromList(c.id) }
  function menu(c: Chat, x: number, y: number, byKeyboard: boolean) { tip = undefined; store.menu = { x, y, name: c.title, items: info.choices(c, byKeyboard) } }
  function groupMenu(g: ChatGroup, x: number, y: number, byKeyboard: boolean) { tip = undefined; store.menu = { x, y, name: g.title, items: info.groupChoices(g, byKeyboard) } }

  // On a phone, what people do most with a chat is one pull away: read or unread to the right, and the pin to the left. One you have left can be deleted there.
  $effect(() => { if (phone && search.words && !away) return closes(() => search.clear(), 0) })
  function pull(el: HTMLElement, way: -1 | 1): Pull | undefined {
    const c = store.chat(el.dataset.row)
    if (!c || finds || isOpenChat(c)) return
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
      {#if search.words}<button onclick={leave} aria-label="Clear Search" title="Clear Search"><Glyph name="clear" size={phone ? 20 : 15} /></button>{/if}
    </div>
{/snippet}
<nav aria-label="Chats" class={{ small, alone }} inert={away}>
  {#if phone}
    <div class="top"><h1>Chats</h1><button class="you" onclick={() => (you.settings = true)} aria-label="Settings"><img src={picture(store.myIcon, 'person', store.myPicture, store.dark)} alt="" /></button></div>
  {:else}
  <div class="top">
    <button class="you" onclick={() => (you.settings = true)} aria-label="Settings" title="Settings"><img src={picture(store.myIcon, 'person', store.myPicture, store.dark)} alt="" /></button>
    {#if !alone}<button class="round" onclick={() => { unname(); store.collapsed = !store.collapsed; store.keep() }} aria-expanded={!small} aria-label={small ? 'Expand Sidebar' : 'Collapse Sidebar'} title={small ? 'Expand Sidebar' : 'Collapse Sidebar'}><Glyph name="sidebar" /></button>{/if}
    <button class="round" onclick={() => people.begin()} aria-label="New Chat" title="New Chat"><Glyph name="compose" /></button>
  </div>
  {#if !small}{@render find()}{/if}
  {/if}
  <div class="rows" id="rows" bind:this={rows} onscroll={unname} {@attach phone && pulls('.row', pull)}>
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
      {#if line.kind === 'group'}
        {const g = $derived(line.group)}
        {#if small}
          {const gChats = $derived(chatsInGroup(store.chats, g, store.looking))}
          {const gSelected = $derived(gChats.some(c => c.id === marked))}
          {const gUnread = $derived(gChats.some(c => isUnread(c) && !c.pinned_at))}
          <button class={['row', 'tile', { chosen: gSelected, first: line.id === firstUnpinned }]} id="row-{line.id}" data-row={line.id} tabindex={line.id === stop ? 0 : -1}
            aria-current={gSelected ? 'true' : undefined} aria-haspopup="dialog" aria-expanded={openTile?.group.id === g.id}
            aria-label="{g.title}{gUnread ? '. Unread' : ''}"
            onclick={e => { unname(); openTile = openTile?.group.id === g.id ? undefined : { group: g, anchor: e.currentTarget } }}
            onkeydown={e => key(e, line.id, line)} oncontextmenu={e => { e.preventDefault(); groupMenu(g, e.clientX, e.clientY, false) }}
            onfocus={e => { at = line.id; on = { id: line.id, i }; if (e.currentTarget.matches(':focus-visible')) name(g.title, e.currentTarget, true) }}
            onblur={() => { on = undefined; at = undefined; unname() }}
            onpointerenter={e => name(g.title, e.currentTarget, false)} onpointerleave={unname}>
            <span class={['letters', { over: !isActive(g) }]}>{groupLetters(g.title)}</span>
            {#if gUnread}<i></i>{/if}
          </button>
        {:else}
          <!-- svelte-ignore a11y_no_static_element_interactions -->
          <div class={['group-head', { topgap: i > 0, folded: line.folded, over: !isActive(g) }]} oncontextmenu={e => { e.preventDefault(); groupMenu(g, e.clientX, e.clientY, false) }}>
            <button class="fold" id="row-{line.id}" data-row={line.id} tabindex={line.id === stop ? 0 : -1}
              aria-expanded={!line.folded} aria-label="{g.title}, {line.folded ? 'Folded' : 'Open'}"
              onclick={() => store.toggleGroup(g)} onkeydown={e => key(e, line.id, line)}
              onfocus={() => { at = line.id; on = { id: line.id, i } }} onblur={() => { on = undefined; at = undefined }}>
              <span class="gtitle line">{g.title}</span>
              <span class={['chev', { folded: line.folded }]}><Glyph name="open" size={12} /></span>
              {#if g.pinned_at}<span class="gpin"><Glyph name="pin" size={11} /></span>{/if}
            </button>
            <button class="more" tabindex="-1" onclick={e => { const r = e.currentTarget.getBoundingClientRect(); groupMenu(g, r.left, r.bottom + 4, !e.detail) }} aria-haspopup="menu" aria-label="Options for {g.title}" title="Options for {g.title}"><Glyph name="more" size={16} /></button>
          </div>
        {/if}
      {:else if line.kind === 'inGroup'}
        {const chat = $derived(line.chat)}{const unread = $derived(isUnread(chat))}
        <button class={['row', 'grouped', { asks: chat.asks, chosen: chat.id === marked, over: !isActive(chat) && !isOpenChat(chat) }]} id="row-{chat.id}" data-row={chat.id} tabindex={chat.id === stop ? 0 : -1}
          aria-current={chat.id === marked ? 'true' : undefined}
          aria-label="{chat.title}, {line.group.title}{isUnlisted(chat, line.group) ? ', Unlisted' : ''}{unread ? ', Unread' : ''}{chat.asks ? `, ${asksIn(chat)}` : ''}"
          onclick={() => open(chat)} onkeydown={e => key(e, chat.id, line)} oncontextmenu={e => { e.preventDefault(); menu(chat, e.clientX, e.clientY, false) }}
          onfocus={() => { at = chat.id; on = { id: chat.id, i } }} onblur={() => { on = undefined; at = undefined }}>
          <span class={['mark', { unread }]}>
            {#if chat.direct}<Faces {chat} size={20} />
            {:else}<Glyph name={isListed(chat, line.group) ? 'hash' : 'lock'} size={isListed(chat, line.group) ? 15 : 14} />{/if}
          </span>
          {#if chat.asks}<span class="both-lines"><span class={['gname line', { unread }]}>{chat.title}</span><span class="last line">{@render asks(chat)}</span></span>{:else}<span class={['gname line', { unread }]}>{chat.title}</span>{/if}
          {#if unread}<i><span class="unseen">Unread</span></i>{/if}
        </button>
      {:else}
        {const chat = $derived(line.chat)}{const unread = $derived(isUnread(chat))}
        {const who = $derived(finds ? matching(chat, search.query, chat.group_title ?? line.group?.title)?.join(', ') || undefined : undefined)}
        <button class={['row', { chosen: chat.id === marked, first: line.id === firstUnpinned, loose: line.id === firstLoose }]} id="row-{chat.id}" data-row={chat.id} tabindex={chat.id === stop ? 0 : -1}
          aria-current={chat.id === marked ? 'true' : undefined} aria-label={small ? `${chat.title}. ${chat.asks ? asksIn(chat) : preview(chat)}${unread ? '. Unread' : ''}${chat.pinned_at ? '. Pinned' : ''}` : undefined}
          onclick={() => open(chat)} onkeydown={e => key(e, chat.id, line)} oncontextmenu={e => { e.preventDefault(); menu(chat, e.clientX, e.clientY, false) }}
          onfocus={e => { at = chat.id; on = { id: chat.id, i }; if (finds) search.choose(chat.id); if (e.currentTarget.matches(':focus-visible')) name(chat.title, e.currentTarget, true) }} onblur={() => { on = undefined; at = undefined; unname() }}
          onpointerenter={e => name(chat.asks ? `${chat.title}: ${asksIn(chat)}` : chat.title, e.currentTarget, false)} onpointerleave={unname}>
          <span class={{ over: !isActive(chat) }}><Faces {chat} size={phone ? 52 : 42} /></span>
          {#if small}{#if unread}<i></i>{/if}{:else}
            <span class="words">
              <span class="both">
                <span class="title-wrap"><b class="line">{chat.title}</b>{#if line.group}<span class="of line">{line.group.title}</span>{/if}</span>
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
            <FoundRow {found} chat={c} group={store.groupOf(c)?.title ?? found.group_title} stacks={large} />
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
  {#if phone}<div class="dock">{@render find()}<button class="round" onclick={() => people.begin()} aria-label="New Chat"><Glyph name="compose" size={22} /></button></div>{/if}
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
  .find:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  .find input { flex: 1; min-width: 0; height: 32px; color: var(--ink); user-select: text; -webkit-user-select: text; }
  .find button { width: 24px; height: 24px; flex: none; margin-right: -4px; display: grid; place-items: center; } .find button:hover { color: var(--ink); }
  h2 { padding: 8px 12px 2px; font-size: var(--t-detail); font-weight: 500; color: var(--secondary); }
  .note { padding: 16px 12px; text-align: center; font-size: var(--t-second); color: var(--secondary); overflow-wrap: anywhere; }
  .rows { flex: 1; overflow-y: auto; padding: 4px 8px 8px; }
  .ask-wrap { padding: 8px 12px; }
  .ask-pop { padding: 16px; }

  /* Group heading: folds on press, shows chevron and options on hover (or always when narrow/folded). */
  .group-head { display: flex; align-items: center; min-height: 32px; margin-bottom: 2px; }
  .group-head.topgap { margin-top: 12px; }
  .fold { flex: 1; min-width: 0; display: flex; align-items: center; gap: 6px; min-height: 32px; padding: 0 8px 0 12px; border-radius: var(--item); }
  .fold:focus-visible { outline-offset: -2px; }
  .gtitle { font-size: var(--t-control); font-weight: 600; color: var(--ink); }
  .chev { flex: none; display: grid; place-items: center; color: var(--secondary); opacity: 0; transition: transform var(--quick) ease-out, opacity var(--quick) ease-out; }
  .chev.folded { transform: rotate(-90deg); opacity: 1; }
  .gpin { flex: none; margin-left: auto; color: var(--secondary); }
  .more { width: 28px; height: 32px; flex: none; display: grid; place-items: center; color: var(--secondary); opacity: 0; border-radius: var(--item); transition: opacity var(--quick) ease-out; }
  .more:hover { background: var(--hover); color: var(--ink); }
  .group-head:hover :is(.chev, .more), .group-head:focus-within :is(.chev, .more), .alone .group-head :is(.chev, .more) { opacity: 1; }

  .row { position: relative; width: 100%; display: flex; align-items: center; gap: 10px; min-height: 60px; padding: 8px 12px; margin-bottom: 2px; border-radius: var(--row); }
  .row.grouped { min-height: 28px; padding: 0 12px; gap: 8px; }
  .alone .group-head { min-height: 40px; } .alone .fold { min-height: 40px; }
  .alone .row.grouped { min-height: 38px; }
  .found { align-items: flex-start; min-height: 0; }
  .row:not(.chosen):hover { background: var(--hover); }
  .row:focus-visible { outline-offset: -2px; }
  .loose { margin-top: 12px; }
  .over { opacity: 0.55; }
  .mark { width: 20px; flex: none; display: grid; place-items: center; color: var(--secondary); }
  .mark.unread { color: var(--ink); }
  .gname { flex: 1; font-size: var(--t-control); color: var(--ink); }
  .gname.unread { font-weight: 600; }
  /* A question waits here, so it has a line of its own. */
  .row.asks { min-height: 44px; padding: 5px 12px; } .both-lines { flex: 1; min-width: 0; display: grid; gap: 1px; } .both-lines .last { color: var(--secondary); } .asked { font-weight: 600; color: var(--ink); }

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
    .top { height: var(--header); padding: var(--safe-top) 8px 0 var(--side); } h1 { flex: 1; font-size: var(--t-screen); font-weight: 700; letter-spacing: -0.01em; }
    .you { width: 48px; height: 48px; display: grid; place-items: center; }
    .rows { padding: 4px 8px 12px; touch-action: pan-y; overscroll-behavior: contain; }
    .dock { flex: none; display: flex; align-items: center; gap: 8px; padding: 8px var(--side) calc(8px + var(--foot)); }
    .find { flex: 1; min-width: 0; min-height: 48px; background: var(--control); margin: 0; padding: 0 16px; } .find input { height: 48px; } .find button { width: 48px; height: 48px; margin-right: -14px; }
    .row { min-height: 76px; gap: 14px; padding: 10px 8px; } .row:active { background: var(--hover); }
    .both { align-items: flex-start; } .title-wrap b { font-size: var(--t-large); } .both > :global(svg) { margin-top: 5px; } time { margin-top: 3px; }
    .last { white-space: normal; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; } i { width: 10px; height: 10px; margin-top: 6px; }
    .group-head, .fold { min-height: 48px; } .fold { padding-left: 8px; } .more { width: 48px; height: 48px; } .group-head :is(.chev, .more) { opacity: 1; }
    .row.grouped.asks { padding-block: 8px; } .row.grouped { min-height: 48px; gap: 12px; padding: 0 8px 0 10px; } .grouped i { margin-top: 0; } .found { min-height: 0; }
    .ask-wrap { padding: 8px; } h2 { padding: 12px 8px 4px; font-size: var(--t-second); }
  }

  /* Narrower than on the Mac, where the window's own buttons sit above the icons. */
  .small { width: 72px; }
  .small .top { height: auto; flex-direction: column; padding: 10px 0 8px; } .small .you { margin-right: 0; }
  .small .rows { scrollbar-width: none; }
  .small .row { width: 56px; height: 56px; min-height: 0; justify-content: center; padding: 0; margin-bottom: 4px; }
  .letters { width: 40px; height: 40px; display: grid; place-items: center; border-radius: var(--row); background: var(--control); font-size: var(--t-title); font-weight: 600; color: var(--ink); letter-spacing: -0.02em; }
  .small .chosen .letters { background: var(--page); }
  /* With no pin beside the icons, a line sets the pinned ones apart. */
  .small .first { margin-top: 17px; } .small .first::before { content: ''; position: absolute; left: 14px; top: -11px; width: 28px; height: 1px; background: var(--divider); }
  /* The gap keeps it apart from an icon of the same color. */
  .small i { position: absolute; top: 4px; right: 4px; width: 14px; height: 14px; border: 2px solid var(--sidebar); } .small .chosen i { border-color: var(--selection); }
  .tip { position: fixed; z-index: 8; translate: 0 -50%; max-width: 260px; padding: 7px 12px; font-weight: 500; overflow-wrap: anywhere; pointer-events: none; }
</style>
