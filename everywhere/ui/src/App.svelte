<script lang="ts">
  import { untrack } from 'svelte'
  import { placeOf } from './lib/chats'
  import { copy } from './lib/hilltop'
  import { wear } from './lib/look'
  import { store } from './lib/store.svelte'
  import { you } from './lib/you.svelte'
  import AddDevice from './screens/AddDevice.svelte'
  import AlreadyUse from './screens/AlreadyUse.svelte'
  import Chat from './screens/Chat.svelte'
  import Menu from './screens/Menu.svelte'
  import Join from './screens/Join.svelte'
  import Jump from './screens/Jump.svelte'
  import Settings from './screens/Settings.svelte'
  import Shortcuts from './screens/Shortcuts.svelte'
  import Sidebar from './screens/Sidebar.svelte'
  import SignIn from './screens/SignIn.svelte'
  import YourSheets from './screens/YourSheets.svelte'

  let chat = $state<Chat>()
  const system = matchMedia('(prefers-color-scheme: dark)'), narrow = matchMedia('(max-width: 640px)'), cramped = matchMedia('(max-width: 839px)')
  let dark = $state(system.matches), tight = $state(narrow.matches), over = $state(cramped.matches)
  system.addEventListener('change', e => (dark = e.matches)); narrow.addEventListener('change', e => (tight = e.matches)); cramped.addEventListener('change', e => (over = e.matches))
  $effect.pre(() => wear(store.look, dark, store.step))
  void store.begin()
  void you.begin()

  // Nobody here yet: the way in is the whole window.
  const joining = $derived(store.joining ?? (store.phase === 'ready' && !store.chats.length ? { link: '' } : undefined))
  // The message box has the keyboard whenever a chat is there to write in.
  // Only going somewhere moves it, not what arrives there.
  $effect(() => { void store.selection; void store.thread; void store.asked; if (store.phase === 'ready' && !joining && !store.jumping && !store.helping && !you.open && !(tight && store.listing)) { const to = chat; untrack(() => to?.write()) } })

  function key(e: KeyboardEvent) {
    if (e.isComposing || (you.open && you.key(e))) return
    const k = e.key, writing = e.target instanceof HTMLTextAreaElement || e.target instanceof HTMLInputElement
    if (e.ctrlKey && !e.altKey) {
      if (k === 'k') store.jumping = !store.jumping
      else if (k === 'n') store.startJoining()
      else if (k === 'Tab') store.move(e.shiftKey ? -1 : 1)
      else if (k === '+' || k === '=') store.resize(1)
      else if (k === '-') store.resize(-1)
      else if (k === '0') store.resize(0)
      else if (k === ',') you.settings = true
      else if (k === 'q') void store.quit()
      else if (k === '/') store.helping = !store.helping
      else return
    } else if (e.altKey && (k === 'ArrowDown' || k === 'ArrowUp')) store.move(k === 'ArrowDown' ? 1 : -1)
    else if (k === 'Escape' && store.helping) store.helping = false
    else if (k === 'Escape' && store.joining) store.joining = undefined
    else if (k === 'Escape' && store.arriving && !store.chats.length) { you.stopWaiting(); store.arriving = undefined }
    else if (writing || e.ctrlKey || e.altKey || e.metaKey || joining || store.jumping || store.helping) return
    else if (k === 'j' || k === 'ArrowDown') void chat?.step(1)
    else if (k === 'k' || k === 'ArrowUp') void chat?.step(-1)
    else if (k === 'g') chat?.edge(false)
    else if (k === 'G') chat?.edge(true)
    else if (k === 'r') chat?.reply()
    else if (k === 'Escape' && store.thread) store.closeThread()
    else if (k === 'i' || k === 'Escape' || (k === 'Enter' && !(e.target instanceof HTMLButtonElement))) chat?.write()
    else if (k === '?') store.helping = true
    else if (k === 'y') {
      const id = (document.activeElement as HTMLElement | null)?.dataset.id, m = [store.selection ?? '', placeOf(store.selection ?? '', store.thread)].flatMap(p => store.messages.get(p) ?? []).find(m => m.id === id)
      if (m) void copy(m.text)
    } else return
    e.preventDefault()
  }
</script>

<svelte:window onkeydown={key} />

<div class="app">
  {#if store.phase === 'failed'}<p class="failed" role="alert">{store.problem}</p>
  {:else if store.arriving && store.phase === 'ready' && !store.chats.length && !store.joining}<AlreadyUse />
  {:else if joining}<Join {joining} />
  {:else if store.phase === 'ready' && store.selected}
    {#if !tight || store.listing}<Sidebar />{/if}
    {#if !tight || !store.listing}<Chat bind:this={chat} chat={store.selected} narrow={over} />{/if}
  {/if}
  {#if store.jumping}<Jump />{/if}
  {#if store.helping}<Shortcuts />{/if}
  {#if you.settings}<div class={{ under: you.sheet }}><Settings /></div>{/if}
  {#if you.sheet?.kind === 'signIn'}<SignIn pair={you.sheet.pair} username={you.sheet.username} />
  {:else if you.sheet?.kind === 'addDevice'}<AddDevice />
  {:else if you.sheet}<YourSheets sheet={you.sheet} />{/if}
  {#if store.menu}{#key store.menu}<Menu menu={store.menu} />{/key}{/if}
</div>

<style>
  .app { height: 100%; display: flex; }
  /* One sheet at a time. This one is there again when the other closes. */
  .under { display: none; }
  .failed { margin: auto; max-width: 420px; padding: 24px; text-align: center; color: var(--alert); }
</style>
