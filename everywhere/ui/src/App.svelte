<script lang="ts">
  import { tick, untrack } from 'svelte'
  import { hasAgents, isActive, placeOf } from './lib/chats'
  import { copyMessage } from './lib/clipboard'
  import { onlyOurMenu } from './lib/fields'
  import { search } from './lib/found.svelte'
  import { sidebarLines } from './lib/groups'
  import { info } from './lib/info.svelte'
  import { allowsKeyBehindModal } from './lib/live'
  import { wear } from './lib/look'
  import { files } from './lib/files.svelte'
  import { closeWindow } from './lib/hilltop'
  import { markup } from './lib/markup.svelte'
  import { people } from './lib/people.svelte'
  import { reactions } from './lib/reactions.svelte'
  import { sharing } from './lib/share.svelte'
  import { store } from './lib/store.svelte'
  import { you } from './lib/you.svelte'
  import AddDevice from './screens/AddDevice.svelte'
  import AlreadyUse from './screens/AlreadyUse.svelte'
  import BrowseChats from './screens/BrowseChats.svelte'
  import Chat from './screens/Chat.svelte'
  import DeleteMessage from './screens/DeleteMessage.svelte'
  import LeaveGroup from './screens/LeaveGroup.svelte'
  import MarkUp from './screens/MarkUp.svelte'
  import Menu from './screens/Menu.svelte'
  import NewChat from './screens/NewChat.svelte'
  import React from './screens/React.svelte'
  import Tip from './screens/Tip.svelte'
  import Join from './screens/Join.svelte'
  import Pictures from './screens/Pictures.svelte'
  import Settings from './screens/Settings.svelte'
  import Share from './screens/Share.svelte'
  import Shortcuts from './screens/Shortcuts.svelte'
  import Sidebar from './screens/Sidebar.svelte'
  import SignIn from './screens/SignIn.svelte'
  import Start from './screens/Start.svelte'
  import YourSheets from './screens/YourSheets.svelte'

  let chat = $state<Chat>(), list = $state<Sidebar>()
  const narrow = matchMedia('(max-width: 640px)'), cramped = matchMedia('(max-width: 839px)')
  let tight = $state(narrow.matches), over = $state(cramped.matches)
  narrow.addEventListener('change', e => (tight = e.matches)); cramped.addEventListener('change', e => (over = e.matches))
  $effect.pre(() => wear(store.look, store.dark, store.step, store.still))
  void store.begin()
  void you.begin()

  // Nobody here yet: the way in is the whole window. A new chat beside others leaves the list where it is.
  const isNew = $derived(store.phase === 'ready' && !store.chats.length)
  const modal = $derived(store.hasModal)
  const away = $derived(!!store.joining || isNew || store.starting || modal)
  $effect(() => { if (!modal && !store.helping) store.looked() })
  $effect(() => people.giveIcons(store.chats))
  // The message box has the keyboard whenever a chat is there to write in.
  // Only going somewhere moves it, not what arrives there.
  $effect(() => { void store.selection; void store.thread; void store.asked; if (store.phase === 'ready' && !away && !store.helping && !you.open && !sharing.showing && !(tight && store.listing)) { const to = chat; untrack(() => to?.write()) } })

  // Going up and down in the list is through what it shows.
  const listed = $derived(search.query && (!store.collapsed || tight) ? search.chats : sidebarLines(store.groups, store.chats, store.folded, store.selection, store.looking).filter(l => l.kind !== 'group').map(l => l.chat))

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
    if (files.viewing || markup.open) return
    if (pointed && !writing && !away && !store.helping && !e.altKey && !e.metaKey && (e.ctrlKey ? k === 'v' : k.length === 1 && !(k === ' ' && e.target instanceof HTMLButtonElement))) { chat?.write(); return }
    if (e.ctrlKey && e.shiftKey && !e.altKey && 'ib'.includes(k.toLowerCase())) people.add(k.toLowerCase() === 'i' ? 'invite' : 'agent')
    else if (e.ctrlKey && e.shiftKey && !e.altKey && k.toLowerCase() === 'a') { if (store.selected && isActive(store.selected) && !store.joining && !store.starting) files.choose(placeOf(store.selected.id, store.thread)) }
    else if (e.ctrlKey && e.shiftKey && !e.altKey && k.toLowerCase() === 'm') { if (!away && !store.helping && !you.open && !store.menu && markup.last) markup.waiting(...markup.last) }
    else if (e.ctrlKey && e.shiftKey && !e.altKey && k.toLowerCase() === 'r') { if (store.selected && isActive(store.selected)) store.toggle(store.selected) }
    else if (e.ctrlKey && e.shiftKey && !e.altKey && k.toLowerCase() === 't') void store.openNewReplies()
    else if (e.ctrlKey && e.altKey && k.toLowerCase() === 'i') { if (!away) { store.listing = false; info.toggle(true) } }
    else if (e.ctrlKey && e.altKey && k.toLowerCase() === 'b') { const g = store.groupOf(store.selected); if (!away && g && isActive(g)) store.browse(g.id) }
    else if (e.ctrlKey && e.altKey && k.toLowerCase() === 's') { store.collapsed = !store.collapsed; store.keep() }
    else if (e.ctrlKey && !e.altKey) {
      if (k === 'k' || k === 'f') search.begin(tight)
      else if (k === 'n') people.begin()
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
    else if (k === 'Escape' && store.starting) store.starting = false
    else if (k === 'Escape' && people.adding) people.adding = undefined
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

<svelte:window onkeydown={key} oncontextmenu={onlyOurMenu} onpointerdown={() => (pointed = true)} />

<div class="app">
  {#if store.phase === 'failed'}<div class="failed"><p role="alert">{store.problem}</p><button class="act first" onclick={() => void store.load()}>Try Again</button></div>
  {:else if store.joining}<Join joining={store.joining} />
  {:else if isNew && store.arriving}<AlreadyUse />
  {:else if isNew}<Start />
  {:else if store.phase === 'ready' && store.selected}
    {#if !tight || store.listing && !store.starting}<Sidebar bind:this={list} alone={tight} />{/if}
    {#if store.starting}<Start />{:else if !tight || !store.listing}<Chat bind:this={chat} chat={store.selected} narrow={store.collapsed ? tight : over} />{/if}
  {/if}
  {#if files.viewing}<Pictures />{/if}
  {#if markup.open}{#key markup.open}<MarkUp opened={markup.open} />{/key}{/if}
  {#if store.startingIn}{#key store.startingIn}<NewChat place={store.startingIn} />{/key}{/if}
  {#if store.browsingIn}<BrowseChats groupId={store.browsingIn} />{/if}
  {#if store.leavingGroup}<LeaveGroup group={store.leavingGroup} />{/if}
  {#if store.deleting}<DeleteMessage message={store.deleting} />{/if}
  {#if store.helping}<Shortcuts />{/if}
  {#if you.settings}<div class={{ under: you.sheet }}><Settings /></div>{/if}
  {#if you.sheet?.kind === 'signIn'}<SignIn pair={you.sheet.pair} username={you.sheet.username} />
  {:else if you.sheet?.kind === 'addDevice'}<AddDevice />
  {:else if you.sheet}<YourSheets sheet={you.sheet} />{/if}
  {#if sharing.showing}<Share />{/if}
  {#if reactions.asking && reactions.anchor}<React asking={reactions.asking} anchor={reactions.anchor} />{/if}
  {#if store.menu}{#key store.menu}<Menu menu={store.menu} />{/key}{/if}
  <Tip />
</div>

<style>
  .app { height: 100%; display: flex; }
  /* One sheet at a time. This one is there again when the other closes. */
  .under { display: none; }
  .failed { margin: auto; max-width: 420px; padding: 24px; display: grid; justify-items: center; gap: 16px; text-align: center; }
</style>
