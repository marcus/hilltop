<script lang="ts">
  import MemberProfile from './screens/MemberProfile.svelte'
  import { tick, untrack } from 'svelte'
  import { closes } from './lib/back'
  import { hasAgents, isActive, others, placeOf } from './lib/chats'
  import { copyMessage } from './lib/clipboard'
  import { onlyOurMenu } from './lib/fields'
  import { search } from './lib/found.svelte'
  import { chatsOf, sidebarLines } from './lib/groups'
  import { tap } from './lib/finger'
  import { info } from './lib/info.svelte'
  import { allowsKeyBehindModal } from './lib/live'
  import { wear } from './lib/look'
  import { files } from './lib/files.svelte'
  import { busy, closeWindow, noticeChats, onTrayUpdate } from './lib/hilltop'
  import { markup } from './lib/markup.svelte'
  import { people } from './lib/people.svelte'
  import { android, phone } from './lib/phone'
  import Crop from './screens/Crop.svelte'
  import { reactions } from './lib/reactions.svelte'
  import { room } from './lib/room.svelte'
  import { sharing } from './lib/share.svelte'
  import { store } from './lib/store.svelte'
  import { you } from './lib/you.svelte'
  import AddDevice from './screens/AddDevice.svelte'
  import AddPeople from './screens/AddPeople.svelte'
  import AlreadyUse from './screens/AlreadyUse.svelte'
  import BrowseChats from './screens/BrowseChats.svelte'
  import Chat from './screens/Chat.svelte'
  import DeleteMessage from './screens/DeleteMessage.svelte'
  import LeaveGroup from './screens/LeaveGroup.svelte'
  import MarkUp from './screens/MarkUp.svelte'
  import Menu from './screens/Menu.svelte'
  import MenuSheet from './screens/MenuSheet.svelte'
  import NewChat from './screens/NewChat.svelte'
  import NewGroup from './screens/NewGroup.svelte'
  import React from './screens/React.svelte'
  import Tip from './screens/Tip.svelte'
  import Join from './screens/Join.svelte'
  import Movie from './screens/Movie.svelte'
  import Pictures from './screens/Pictures.svelte'
  import SelectText from './screens/SelectText.svelte'
  import Settings from './screens/Settings.svelte'
  import Share from './screens/Share.svelte'
  import Shortcuts from './screens/Shortcuts.svelte'
  import Side from './screens/Side.svelte'
  import Sidebar from './screens/Sidebar.svelte'
  import SignIn from './screens/SignIn.svelte'
  import Start from './screens/Start.svelte'
  import YourSheets from './screens/YourSheets.svelte'

  let chat = $state<Chat>(), list = $state<Sidebar>()
  const cramped = matchMedia('(max-width: 839px)'), tight = $derived(room.one)
  let over = $state(phone || cramped.matches)
  if (!phone) cramped.addEventListener('change', e => (over = e.matches))
  $effect.pre(() => wear(store.look, store.dark, phone ? room.scale : 1.1 ** store.step, store.still))
  // Windows asks again a minute later if a transfer or a draft save is still in progress.
  if (store.isWindows) onTrayUpdate(since => void store.updateInTray(since, () =>
    store.phase === 'ready' && !busy() && !store.hasModal && !store.joining && !you.sheet && !you.busy &&
    !sharing.showing && !markup.open && !reactions.making && !files.choosing.size &&
    !store.chats.some(c => c.pending > 0) && !files.sending.size && ![...files.adding.values()].some(n => n > 0) &&
    ![...files.states.values()].some(s => s.kind === 'loading')))
  void store.begin()
  if (android) $effect(() => {
    if (store.phase !== 'ready') return
    const chats = store.chats.filter(isActive)
    void noticeChats(chats.filter(c => others(c).length).map(c => c.id),
      Object.fromEntries(chats.map(c => [c.id, Math.max(c.unread, c.marked_unread ? 1 : 0)])),
      sharing.showing || chats.some(c => c.pending > 0) || files.sending.size > 0 || [...files.adding.values()].some(n => n > 0))
  })
  void you.begin()

  // Nobody here yet: the way in is the whole window.
  const isNew = $derived(store.phase === 'ready' && !store.chats.length)
  const modal = $derived(store.hasModal)
  const away = $derived(!!store.joining || isNew || modal)
  $effect(() => { if (!modal && !store.helping) store.looked() })
  $effect(() => people.giveIcons(store.chats))
  // The message box has the keyboard whenever a chat is there to write in.
  // Only going somewhere moves it, not what arrives there.
  if (phone) $effect(() => { if (store.toWrite) untrack(() => void tick().then(() => chat?.write())) })
  else $effect(() => { void store.selection; void store.thread; void store.asked; if (store.phase === 'ready' && !away && !store.helping && !you.open && !sharing.showing && !(tight && store.listing)) { const to = chat; untrack(() => to?.write()) } })

  // On a phone, Back goes from a thread to its chat, and from there to the list.
  if (phone) {
    const inChat = $derived(!tight || !store.listing), talks = $derived(store.phase === 'ready' && !!store.selected)
    $effect(() => { if (!tight) store.listing = false })
    $effect(() => { void store.listing; if (store.phase === 'ready') store.keep() })
    $effect(() => { if (talks && tight && inChat) return closes(() => (store.listing = true), 1) })
    $effect(() => { if (talks && inChat && store.thread) return closes(() => store.closeThread(), 2) })
    $effect(() => { void store.selection; void store.listing; untrack(() => (info.of = undefined)) })
    $effect(() => { if (store.arriving && isNew) return closes(() => { you.stopWaiting(); you.problem = ''; store.arriving = store.arriving === 'menu' ? undefined : 'menu' }) })
    $effect(() => { if (store.joining) return closes(() => (store.joining = undefined)) })
  }

  /** Adding to a group goes through the chat everyone in it is in. */
  const adding = $derived.by(() => {
    const it = store.adding, whole = store.group(it?.place), chat = store.chat(whole ? whole.general : it?.place)
    return it && chat && { key: it, to: { chat, group: store.groupOf(chat), whole: !!whole, agents: !!it.agents } }
  })

  // Going up and down in the list is through what it shows.
  const listed = $derived(search.query && (!store.collapsed || tight) ? search.chats : chatsOf(sidebarLines(store.groups, store.chats, store.folded, store.selection, store.looking)))

  /** WebKitGTK says nothing about the Menu key. So whatever has the keyboard is told here, as if by the pointer. */
  function askForMenu() {
    if (chat?.menu()) return
    const el = document.activeElement as HTMLElement | null, r = el?.getBoundingClientRect(), at = !el?.isContentEditable && r ? { clientX: r.left + 24, clientY: r.bottom - 8 } : {}
    el?.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, ...at }))
  }

  /** Letters are for reading once Esc or an arrow has left the message box. After a press of the pointer they are words, and go there. */
  let pointed = false
  function key(e: KeyboardEvent) {
    if (/^(Esc|Tab|Arrow|Page|Home|End)/.test(e.key)) pointed = false
    if (e.key === 'ContextMenu' || e.key === 'F10' && e.shiftKey) { e.preventDefault(); askForMenu(); return }
    if (e.isComposing) return
    if (sharing.showing && !markup.open) {
      if (e.key === 'Escape') { e.preventDefault(); sharing.cancel(); return }
      // Nothing behind it hears a key.
      if (!e.ctrlKey || !'qw+=-0'.includes(e.key)) return
    } else if (you.open && you.key(e)) return
    else if (modal) {
      if (e.key === 'Escape') { e.preventDefault(); store.closeModal(); return }
      if (!allowsKeyBehindModal(e.key, e.ctrlKey && !e.altKey && !e.shiftKey)) return
    }
    const k = e.key, writing = e.target instanceof HTMLTextAreaElement || e.target instanceof HTMLInputElement || (e.target as HTMLElement).isContentEditable
    if (files.viewing || markup.open || reactions.making) return
    if (pointed && !writing && !away && !store.helping && !e.altKey && !e.metaKey && (e.ctrlKey ? k === 'v' : k.length === 1 && !(k === ' ' && e.target instanceof HTMLButtonElement))) { chat?.write(); return }
    if (e.ctrlKey && e.shiftKey && !e.altKey && 'ib'.includes(k.toLowerCase())) { if (store.selected && isActive(store.selected) && !store.joining) store.addTo(store.selected, k.toLowerCase() === 'b') }
    else if (e.ctrlKey && e.shiftKey && !e.altKey && k.toLowerCase() === 'n') { if (!isNew) store.beginGroup() }
    else if (e.ctrlKey && e.shiftKey && !e.altKey && k.toLowerCase() === 'a') { if (store.selected && isActive(store.selected) && !store.joining) files.choose(placeOf(store.selected.id, store.thread)) }
    else if (e.ctrlKey && e.shiftKey && !e.altKey && k.toLowerCase() === 'm') { if (!away && !store.helping && !you.open && !store.menu && markup.last) markup.waiting(...markup.last) }
    else if (e.ctrlKey && e.shiftKey && !e.altKey && k.toLowerCase() === 'r') { if (store.selected && isActive(store.selected)) store.toggle(store.selected) }
    else if (e.ctrlKey && e.shiftKey && !e.altKey && k.toLowerCase() === 't') void store.openNewReplies()
    else if (e.ctrlKey && e.altKey && k.toLowerCase() === 'i') { if (!away) { store.listing = false; info.toggle(true) } }
    else if (e.ctrlKey && e.altKey && k.toLowerCase() === 'b') { const g = store.groupOf(store.selected); if (!away && g && isActive(g) && !g.alone) store.browse(g.id) }
    else if (e.ctrlKey && e.altKey && k.toLowerCase() === 's') { store.collapsed = !store.collapsed; store.keep() }
    else if (e.ctrlKey && !e.altKey) {
      if (k === 'k' || k === 'f') search.begin(tight)
      else if (k === 'n') { if (!isNew) people.begin() }
      else if (k === 'r') { if (!away && !store.helping) chat?.previous() }
      else if (k === 'o') store.startJoining()
      else if (k === 'l') { if (away) return; store.listing = tight; void tick().then(() => list?.focus()) }
      else if (k === 'Tab') store.move(e.shiftKey ? -1 : 1, listed)
      else if (k === '+' || k === '=') store.resize(1)
      else if (k === '-') store.resize(-1)
      else if (k === '0') store.resize(0)
      else if (k.toLowerCase() === 'p' && e.shiftKey) { if (store.selected && hasAgents(store.selected)) void store.pause(store.selected.id, !store.selected.agents_paused) }
      else if (k === ',') you.settings = true
      else if (k === 'w') void closeWindow()
      else if (k === 'q') void store.quit()
      else if (k === '/') store.helping = !store.helping
      else return
    } else if (e.altKey && (k === 'ArrowDown' || k === 'ArrowUp')) store.move(k === 'ArrowDown' ? 1 : -1, listed)
    else if (k === 'Escape' && store.helping) store.helping = false
    else if (k === 'Escape' && store.joining) store.joining = undefined
    else if (k === 'Escape' && store.arriving && isNew) { you.stopWaiting(); store.arriving = undefined }
    else if (writing || e.ctrlKey || e.altKey || e.metaKey || away || store.helping) return
    else if (k === 'j' || k === 'ArrowDown') void chat?.step(1)
    else if (k === 'k' || k === 'ArrowUp') void chat?.step(-1)
    else if (k === 'g') chat?.edge(false)
    else if (k === 'G') chat?.edge(true)
    else if (k === 'r') chat?.reply()
    else if (k === 'e') chat?.react()
    else if (k === 'm') chat?.menu()
    else if (k === 'Escape' && store.thread) store.closeThread()
    else if (k === 'i' || k === 'Escape' || (k === 'Enter' && !(e.target instanceof HTMLButtonElement))) chat?.write()
    else if (k === '?') store.helping = true
    else if (k === 'y') {
      const id = (document.activeElement as HTMLElement | null)?.dataset.id, m = [store.selection ?? '', placeOf(store.selection ?? '', store.thread)].flatMap(p => store.messages.get(p) ?? []).find(m => m.id === id)
      if (m) void copyMessage(m.text)
    } else return
    e.preventDefault()
  }
</script>

<svelte:window onkeydown={key} oncontextmenu={e => { onlyOurMenu(e); if (phone && store.menu) tap() }} onpointerdown={() => (pointed = true)} />

<div class="app">
  {#if store.phase === 'failed'}<div class="failed"><p role="alert">{store.problem}</p><button class="act first" onclick={() => void store.load()}>Try Again</button></div>
  {:else if store.joining}<Join joining={store.joining} />
  {:else if isNew && store.arriving}<AlreadyUse />
  {:else if isNew}<Start />
  {:else if store.phase === 'ready' && store.selected}
    {#if phone}
      <Sidebar bind:this={list} alone={tight} away={tight && !store.listing} />
      <!-- It stays when you go back to the list, so that it's there at once. -->
      <div class={['screen', { alone: tight, gone: tight && store.listing }]} inert={tight && store.listing}><Chat bind:this={chat} chat={store.selected} narrow /></div>
    {:else}
    {#if !tight || store.listing}<Sidebar bind:this={list} alone={tight} />{/if}
    {#if !tight || !store.listing}<Chat bind:this={chat} chat={store.selected} narrow={store.collapsed ? tight : over} />{/if}
    {/if}
  {/if}
  {#if info.of}{const c = $derived(store.chat(info.of))}{#if c}<Side chat={c} narrow done={() => info.close()} />{/if}{/if}
  {#if files.viewing}<Pictures />{/if}
  {#if reactions.making}<Crop making={reactions.making} square close={() => (reactions.making = undefined)} />{/if}
  {#if files.movie}{#key files.movie}<Movie {...files.movie} />{/key}{/if}
  {#if markup.open}{#key markup.open}<MarkUp opened={markup.open} />{/key}{/if}
  {#if store.grouping}<NewGroup />{/if}
  {#if store.startingIn}{const g = $derived(store.group(store.startingIn))}{#if g}{#key g.id}<NewChat group={g} />{/key}{/if}{/if}
  {#if adding}{#key adding.key}<AddPeople {...adding.to} />{/key}{/if}
  {#if store.memberPage}<MemberProfile page={store.memberPage} />{/if}
  {#if store.browsingIn}{const g = $derived(store.group(store.browsingIn))}{#if g}<BrowseChats group={g} />{/if}{/if}
  {#if store.leavingGroup}<LeaveGroup group={store.leavingGroup} />{/if}
  {#if store.deleting}<DeleteMessage message={store.deleting} />{/if}
  {#if store.helping}<Shortcuts />{/if}
  {#if you.settings}<div class={{ under: you.sheet }}><Settings /></div>{/if}
  {#if you.sheet?.kind === 'signIn'}<SignIn pair={you.sheet.pair} username={you.sheet.username} />
  {:else if you.sheet?.kind === 'addDevice'}<AddDevice />
  {:else if you.sheet}<YourSheets sheet={you.sheet} />{/if}
  {#if sharing.showing}<Share />{/if}
  {#if reactions.asking && (phone || reactions.anchor)}<React asking={reactions.asking} anchor={reactions.anchor} />{/if}
  {#if store.selecting}<SelectText message={store.selecting} />{/if}
  {#if store.menu}{#key store.menu}{#if phone}<MenuSheet menu={store.menu} />{:else}<Menu menu={store.menu} />{/if}{/key}{/if}
  <Tip />
</div>

<style>
  .app { height: 100%; display: flex; }
  .screen { position: relative; flex: 1; min-width: 0; height: 100%; display: flex; background: var(--page); }
  .screen.alone { position: absolute; z-index: 1; inset: 0; transition: transform 0.28s cubic-bezier(0.2, 0.8, 0.2, 1), visibility 0s; }
  .screen.gone { transform: translateX(100%); visibility: hidden; transition-delay: 0s, 0.28s; }
  /* One sheet at a time. This one is there again when the other closes. */
  .under { display: none; }
  .failed { margin: auto; max-width: 420px; padding: 24px; display: grid; justify-items: center; gap: 16px; text-align: center; }
</style>
