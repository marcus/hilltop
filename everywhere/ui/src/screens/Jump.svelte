<script lang="ts">
  import { isActive, isUnread, linkIn, placeOf } from '../lib/chats'
  import { files } from '../lib/files.svelte'
  import { info } from '../lib/info.svelte'
  import { markup } from '../lib/markup.svelte'
  import { people } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import Faces from './Faces.svelte'

  // Every chat and everything Hilltop can do, by typing a little of its name.
  let typed = $state(''), choice = $state(0), rows = $state<HTMLElement>()
  const starts = (s: string, t: string) => s.toLowerCase().split(/\s+/).some((_, i, all) => all.slice(i).join(' ').startsWith(t))
  const here = store.selected
  const deeds = [
    { name: 'New Chat', keys: 'Ctrl N', go: () => people.begin() },
    { name: 'Join with a Link', keys: 'Ctrl O', go: () => store.startJoining() },
    ...(store.selected && isActive(store.selected) ? [{ name: 'Attach Files…', keys: 'Ctrl Shift A', go: () => files.choose(placeOf(store.selection!, store.thread)) }, ...(markup.last ? [{ name: 'Mark Up Picture', keys: 'Ctrl Shift M', go: () => markup.waiting(...markup.last!) }] : []), { name: 'Invite Someone', keys: 'Ctrl Shift I', go: () => people.add('invite') }, { name: 'Bring an Agent', keys: 'Ctrl Shift B', go: () => people.add('agent') }] : []),
    ...(here ? [{ name: 'Chat Info', keys: 'Ctrl Alt I', go: () => info.open(true) }, { name: here.pinned_at ? 'Unpin' : 'Pin', keys: '', go: () => info.pin(here) }] : []),
    ...(here && isActive(here) ? [{ name: isUnread(here) ? 'Mark as Read' : 'Mark as Unread', keys: 'Ctrl Shift R', go: () => store.toggle(here) }] : []),
    ...(innerWidth > 640 ? [{ name: store.collapsed ? 'Expand Sidebar' : 'Collapse Sidebar', keys: 'Ctrl Alt S', go: () => { store.collapsed = !store.collapsed; store.keep() } }] : []),
    { name: 'Settings…', keys: 'Ctrl ,', go: () => (you.settings = true) },
    { name: 'Make Text Bigger', keys: 'Ctrl +', go: () => store.resize(1) },
    { name: 'Make Text Smaller', keys: 'Ctrl −', go: () => store.resize(-1) },
    { name: 'Actual Size', keys: 'Ctrl 0', go: () => store.resize(0) },
    { name: 'Keyboard Shortcuts', keys: 'Ctrl /', go: () => (store.helping = true) },
    { name: 'Quit Hilltop', keys: 'Ctrl Q', go: () => void store.quit() },
  ]
  const found = $derived.by(() => {
    const t = typed.trim().toLowerCase()
    const chats = store.chats.filter(c => !t || starts(c.title, t) || c.members.some(m => !m.mine && starts(m.name, t)))
    // With nothing typed, the one you're in comes last, so Enter goes to another.
    const here = t ? [] : chats.filter(c => c.id === store.selection), list = [...chats.filter(c => !here.includes(c)), ...here]
    return [...list.slice(0, 50).map(chat => ({ chat, deed: undefined })), ...deeds.filter(d => !t || starts(d.name, t)).map(deed => ({ chat: undefined, deed }))]
  })
  $effect(() => { void typed; choice = 0 })
  $effect(() => { rows?.children[choice]?.scrollIntoView({ block: 'nearest' }) })

  function go(i: number) {
    const f = found[i]
    if (f?.chat) store.show(f.chat.id); else if (f?.deed) { store.jumping = false; f.deed.go() }
  }
  function key(e: KeyboardEvent) {
    if (e.isComposing) return
    const n = found.length, by = e.key === 'ArrowDown' ? 1 : e.key === 'ArrowUp' ? -1 : 0
    if (by && n) choice = (choice + by + n) % n
    else if (e.key === 'Enter') go(choice)
    else if (e.key === 'Escape') store.jumping = false
    else return
    e.preventDefault(); e.stopPropagation()
  }
  const put = (el: HTMLInputElement) => el.focus()
</script>

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
<div class="behind" onclick={e => { if (e.target === e.currentTarget) store.jumping = false }}>
  <div class="panel floats" role="dialog" aria-label="Jump to a Chat">
    <input bind:value={typed} {@attach put} onkeydown={key} oninput={() => { if (linkIn(typed)) void store.open(typed) }} placeholder="Jump to…" aria-label="Jump to" spellcheck="false" />
    <div class="rows" bind:this={rows} role="listbox" aria-label="Chats and actions">
      {#each found as f, i (f.chat?.id ?? f.deed!.name)}
        <button class={{ chosen: i === choice }} tabindex="-1" role="option" aria-selected={i === choice} onpointermove={() => (choice = i)} onclick={() => go(i)}>
          {#if f.chat}<Faces chat={f.chat} size={26} /><span class="line">{f.chat.title}</span>{:else}<span class="deed line">{f.deed!.name}</span><kbd>{f.deed!.keys}</kbd>{/if}
        </button>
      {:else}<p>Nothing by that name</p>{/each}
    </div>
  </div>
</div>

<style>
  .behind { position: fixed; z-index: 20; inset: 0; display: flex; justify-content: center; align-items: flex-start; padding: min(12vh, 96px) 12px 12px; background: color-mix(in srgb, var(--page), transparent 45%); }
  .panel { width: 440px; max-width: 100%; max-height: 100%; display: flex; flex-direction: column; overflow: hidden; }
  input { height: 48px; flex: none; padding: 0 16px; font-size: var(--t-large); }
  .rows { overflow-y: auto; padding: 0 6px 6px; }
  .rows button { width: 100%; height: 38px; display: flex; align-items: center; gap: 10px; padding: 0 10px; border-radius: var(--item); }
  .rows span.line { flex: 1; } .deed { padding-left: 36px; }
  p { padding: 8px 10px 14px; color: var(--secondary); }
</style>
