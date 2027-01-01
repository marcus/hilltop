<script lang="ts">
  import { flushSync, untrack } from 'svelte'
  import { Box } from '../lib/box'
  import { canHushAgents, greeting, placeOf } from '../lib/chats'
  import { formats } from '../lib/formats'
  import { groupRoom, mentionsFor, type MentionChoice } from '../lib/groups'
  import { pasted } from '../lib/hilltop'
  import { faceOf, picture } from '../lib/icons'
  import { files } from '../lib/files.svelte'
  import { markup } from '../lib/markup.svelte'
  import { phone } from '../lib/phone'
  import { stays } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { Chat, Message } from '../lib/types'
  import type { Format } from '../lib/typing'
  import Attach from './Attach.svelte'
  import FormatBar from './FormatBar.svelte'
  import Glyph from './Glyph.svelte'
  import LinkField from './LinkField.svelte'
  import HushAgents from './HushAgents.svelte'
  import Tray from './Tray.svelte'

  /** `up` goes to what was said, `out` is what Esc does, and `turn` pages through the conversation. */
  let { chat, thread, up, out, turn }: { chat: Chat; thread?: string; up: () => void; out: () => void; turn: (by: number) => void } = $props()
  const place = $derived(placeOf(chat.id, thread)), says = $derived(thread ? 'Reply' : 'Message'), problem = $derived(store.problemIn(thread))
  const text = $derived(store.drafts[place] ?? '')
  export const focus = () => box?.focus()
  /** Back to the words, after a press of something around them. On a phone they still have the keyboard if they had it, and nothing else brings it up. */
  const back = () => { if (!phone) focus() }

  // The box has the words, and the draft follows. Only someone else's change to the draft goes the other way.
  let field = $state<HTMLElement>(), box = $state.raw<Box>()
  let on = $state.raw(new Set<Format>()), bare = $state(true), typed = $state<string>()
  let shown = '', at = ''
  $effect(() => {
    const made = new Box(field!, changed => {
      if (changed) store.write(at, shown = made.now.markdown)
      const now = made.now.formats
      if (now.size !== on.size || [...now].some(f => !on.has(f))) on = now
      const follows = phone || !made.composing
      bare = !made.composing && !made.now.length && made.now.lines[0]!.block.kind === 'text'
      const name = follows ? made.now.mention?.name : undefined
      if (name !== typed) { typed = name; choice = 0; if (name === undefined) refused = undefined }
    }, phone)
    box = made
    return made.listen()
  })
  $effect(() => {
    const words = text, here = place, made = box
    // What was sent may have been nothing but a list with nothing in it.
    const { places } = store.sends
    if (made) untrack(() => { if (here !== at || words !== shown || !words && !made.w.length && places.includes(here)) { at = here; shown = words; made.show(words, markup.goOn(here)) } })
  })

  // Always use the main message box, even with a thread open beside it.
  let pasting = $state(0)
  export function hello() {
    if (thread || !chat.hello || store.selection !== place || store.hasLater.get(place)) return
    if (!box || !bare || on.size || linking || pasting || text || store.editing[place] || files.has(place) || files.choosing.has(place)) return
    return greeting(chat, store.messages.get(place)?.at(-1), store.greeted[place])
  }
  export function sayHello(arrival: Message) {
    if (arrival.chat !== at || place !== at || box?.composing) return
    box?.settle()
    const offer = hello()
    if (offer?.event !== arrival.id) return
    store.greeted[place] = arrival.id
    // Focus during the tap, with the last line already there to scroll into view.
    flushSync(() => store.write(place, offer.text))
    focus()
  }

  // Finishing a name after @. With more than one other person, @everyone is offered too.
  // An agent of the group that isn't in this chat yet is offered as "Add Wren" and joins before you send.
  let choice = $state(0), refused = $state<string>()
  const group = $derived(store.groupOf(chat))
  const found = $derived.by((): MentionChoice[] => {
    if (typed === undefined || typed === refused) return []
    return mentionsFor(typed, chat, group, 6)
  })
  function finish(item: MentionChoice) {
    box?.do(w => { const m = w.mention; if (m) w.insert(`@${item.name} `, m.from, w.to) })
    if (item.adds && item.member) store.addNamed(item.member, thread)
    back()
  }

  // The words a link is for stay marked while its address is typed.
  let linking = $state.raw<{ address: string; exists: boolean; near: DOMRect }>()
  function link() {
    if (phone) box?.finish()
    if (!box || box.composing) return
    box.settle()
    const { from, to } = box.w.linkTarget, here = box.w.linkHere
    if (typeof Highlight === 'function') CSS.highlights.set('linking', new Highlight(box.range(from, to)))
    linking = { address: here?.address ?? '', exists: !!here, near: box.rect(from, to) }
  }
  function linked(address?: string, take = true) { CSS.highlights?.delete('linking'); linking = undefined; if (take) box?.do(w => w.setLink(address)); focus() }
  function apply(f: Format) { if (f === 'link') link(); else { box?.do(w => w.apply(f)); back() } }

  /** Your words set off from where the last line of them ends. A box that shows only some of them is no place for all to come from. */
  function send() {
    if (phone) box?.finish()
    box?.settle()
    const f = field!, r = f.getBoundingClientRect(); sent = true
    void store.send(thread, { chat: chat.id, from: f.scrollHeight > f.clientHeight + 1 ? undefined : { x: r.left + 16, y: r.bottom - 6 } })
  }
  // What the box says about itself comes back once the words that were there are on their way.
  let sent = $state(false)
  $effect(() => { void place; if (text) sent = false })
  function key(e: KeyboardEvent) {
    // While an input method is choosing characters, Enter and the arrows are its own.
    if (!box || e.isComposing || e.keyCode === 229) return
    box.settle(); box.look()
    const plain = !e.ctrlKey && !e.altKey && !e.metaKey, n = found.length
    if (n && plain && !e.shiftKey) {
      if (e.key === 'ArrowDown') { choice = (choice + 1) % n; e.preventDefault(); return }
      if (e.key === 'ArrowUp') { choice = (choice + n - 1) % n; e.preventDefault(); return }
      if (e.key === 'Enter' || e.key === 'Tab') { finish(found[choice]!); e.preventDefault(); return }
      if (e.key === 'Escape') { refused = typed; e.preventDefault(); e.stopPropagation(); return }
    }
    // A key that is held down was meant for something else.
    if (e.key === 'Enter' && (e.ctrlKey || !phone && !e.shiftKey && !e.altKey && !box.w.isInCode)) { e.preventDefault(); if (!e.repeat) send() }
    else if (e.key.toLowerCase() === 'k' && e.ctrlKey && !e.shiftKey && !e.altKey && (box.w.from !== box.w.to || box.w.linkHere)) { e.preventDefault(); e.stopPropagation(); link() }
    else if (box.key(e)) { e.preventDefault(); e.stopPropagation() }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); out() }
    else if (e.key === 'ArrowUp' && plain && !e.shiftKey && store.isBlank(place) && box.w.lines[0]!.block.kind === 'text') {
      if (store.editLast(thread)) { e.preventDefault(); return }
      if (!box.w.length) { e.preventDefault(); up() }
    }
    else if ((e.key === 'PageUp' || e.key === 'PageDown') && plain) { e.preventDefault(); turn(e.key === 'PageUp' ? -1 : 1) }
  }
  function paste(e: ClipboardEvent) { e.preventDefault(); if (e.clipboardData && !files.paste(place, e.clipboardData)) box?.paste(e.clipboardData) }

  async function pasteFromMenu(plain: boolean) {
    const here = place
    pasting++
    try {
      const words = await (plain ? pasted() : files.pasteFrom(here))
      if (place !== here || at !== here) return
      focus()
      if (plain) box?.do(w => w.pastePlain(words))
      else if (words) box?.pasteWords(words)
    } finally { pasting-- }
  }

  function menu(e: MouseEvent) {
    // A phone has its own, and the buttons for the rest are under the words.
    if (phone) return
    e.preventDefault()
    if (!box) return
    const { from, to } = box.w, some = from !== to, r = field!.getBoundingClientRect(), keys = !e.clientX && !e.clientY, act = (what: string) => () => { focus(); document.execCommand(what) }
    store.menu = { x: keys ? r.left : e.clientX, y: keys ? r.top : e.clientY, items: [
      { name: 'Cut', key: 'Ctrl X', off: !some, go: act('cut') }, { name: 'Copy', key: 'Ctrl C', off: !some, go: act('copy') },
      { name: 'Paste', key: 'Ctrl V', go: () => pasteFromMenu(false) },
      { name: 'Paste and Match Style', key: 'Ctrl Shift V', go: () => pasteFromMenu(true) },
      { name: 'Format', items: formats.map(f => ({ name: f.of === 'link' ? 'Link…' : f.name, key: f.key, on: on.has(f.of), line: f.of === 'bullets' || f.of === 'code', go: () => apply(f.of) })) },
      { name: 'Select All', key: 'Ctrl A', line: true, go: () => { focus(); box?.do(w => w.selectAll()) } },
    ] }
  }
</script>

<!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
<footer onmousedown={e => { if (phone && !(e.target as HTMLElement).closest('.words, input:not([type=checkbox])')) e.preventDefault() }}>
  {#if found.length}
    <div class="names floats" role="listbox" aria-label="Members">
      {#each found as item, i (item.id)}
        <button class={{ chosen: i === choice }} role="option" aria-selected={i === choice} aria-label={item.spoken} onmousedown={stays} onclick={() => finish(item)}>
          {#if item.member}{const f = $derived(faceOf(item.adds && group ? groupRoom(group) : chat, item.member))}<img src={picture(f.icon, f.kind, f.photo, store.dark)} alt="" decoding="sync" />
          {:else}<span class="ev"><Glyph name="everyone" size={16} /></span>{/if}
          <b>{item.label}</b><span>{item.subtitle}</span>
        </button>
      {/each}
    </div>
  {/if}
  {#if problem}<p class="problem" role="alert">{problem}</p>{/if}
  <div class={['surface', { writing: store.watching }]}>
    <Tray {place} focus={back} />
    <div class={['words', 'rich', { sent }]} bind:this={field} contenteditable="true" role="textbox" tabindex="0" aria-multiline="true" aria-label={says} data-says={bare ? says : undefined} spellcheck={phone} onkeydown={key} onpaste={paste} oncontextmenu={menu} onblur={() => (typed = undefined)}></div>
    <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
    <div class="tools" onclick={e => { if (e.target === e.currentTarget) back() }}>
      <Attach {place} />
      {#if phone && linking}<LinkField {...linking} done={linked} cancel={() => linked(undefined, false)} />{:else}<FormatBar {on} {apply} />{/if}
      <span class="gap"></span>
      {#if !phone && !thread && canHushAgents(chat)}<HushAgents {chat} />{/if}
      {#key place}<button class="send" disabled={store.isBlank(place)} onmousedown={stays} onclick={send} aria-label="Send" title="Send"><Glyph name="send" size={phone ? 20 : 16} /></button>{/key}
    </div>
  </div>
  {#if phone && !thread && canHushAgents(chat)}<HushAgents {chat} />{/if}
  {#if thread}<label><input type="checkbox" checked={store.also.has(place)} onchange={e => { store.sendAlso(place, e.currentTarget.checked); back() }} />Also send to chat</label>{/if}
</footer>
{#if linking && !phone}<LinkField {...linking} done={linked} cancel={() => linked(undefined, false)} />{/if}

<style>
  footer { position: relative; padding: 4px var(--side) 16px; }
  .surface { border-radius: calc(24px * var(--round)); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--outline), var(--page) 55%); }
  /* The line is only strong while someone writes here. */
  .writing:focus-within { box-shadow: inset 0 0 0 1px var(--outline); }
  .tools { container: tools / inline-size; display: flex; align-items: center; gap: 4px; padding: 0 8px 8px; font-size: var(--t-control); cursor: text; }
  .tools > :global(*) { cursor: default; }
  .gap { margin-left: auto; }
  .send { width: 28px; height: 28px; flex: none; display: grid; place-items: center; margin-left: 4px; border-radius: calc(14px * var(--round)); position: relative; background: var(--control); color: var(--on-button); transition: color 0.24s ease-out; }
  /* Fills from the middle once there is something to send. */
  .send::before { content: ''; position: absolute; inset: 0; background: var(--button); border-radius: inherit; transition: scale 0.24s ease-out; } .send > :global(*) { position: relative; }
  .send:disabled { color: var(--secondary); } .send:disabled::before { scale: 0; }
  .send:active { transform: scale(0.96); }

  /* As the words look in the message they become. In a small window it scrolls sooner, so the conversation keeps its half. */
  .words { position: relative; max-height: min(220px, 40vh); overflow-y: auto; scrollbar-width: none; padding: 12px 16px 6px; }
  .words[data-says]::before { content: attr(data-says); position: absolute; color: var(--secondary); pointer-events: none; }
  .sent[data-says]::before { animation: appear 0.16s ease-out 0.08s backwards; }
  @keyframes appear { from { opacity: 0; } }

  label { width: max-content; display: flex; align-items: center; gap: 7px; margin: 8px 0 -4px 4px; font-size: var(--t-second); }
  input { appearance: none; width: 15px; height: 15px; margin: 0; display: grid; place-items: center; border-radius: calc(4px * var(--round)); box-shadow: inset 0 0 0 1px var(--outline); }
  input:checked { background: var(--button); box-shadow: none; }
  input:checked::after { content: ''; width: 4px; height: 8px; margin-top: -2px; border: solid var(--on-button); border-width: 0 1.5px 1.5px 0; transform: rotate(45deg); }
  .problem { padding: 0 4px 6px; font-size: var(--t-second); color: var(--alert); }
  /* A phone: one row, with what formats the words under them while someone writes. */
  :global(.phone) {
    footer { flex: none; padding: 6px 12px calc(8px + var(--foot)); }
    .surface { display: grid; grid-template-columns: 48px minmax(0, 1fr) 48px; align-items: end; } .surface > :global(.tray) { grid-column: 1 / -1; }
    .tools { display: contents; } .gap { display: none; }
    /* What the keyboard leaves is shared with the conversation, and with the files that wait here. */
    .surface { --room: calc(100vh - var(--keyboard) - var(--header) - 76px); } .surface:has(> :global(.tray)) { --room: calc(100vh - var(--keyboard) - var(--header) - 172px); } footer:has(> label) .surface { --room: calc(100vh - var(--keyboard) - var(--header) - 124px); }
    .words { order: 1; grid-column: 2; padding: 12.4px 2px; max-height: max(calc(1.6em + 24px), min(220px, 45vh, var(--room))); } .tools > :global(:is(.bar, .linking)) { order: 3; grid-column: 1 / -1; } .tools > :global(button:first-child) { order: 0; }
    .surface:not(:focus-within) .tools > :global(.bar) { display: none; }
    /* In the middle of the last line, however large. */
    .tools > :global(button) { margin-bottom: max(0px, (var(--t-message) * 1.45 - 23.2px) / 2); }
    .send.send { order: 2; width: 48px; height: 48px; margin-left: 0; background: none; } .send::before { inset: 6px; border-radius: 50%; } .send:disabled { background: none; }
    label { min-height: 48px; margin: 0 0 -8px 8px; gap: 10px; } input { width: 20px; height: 20px; } input:checked::after { width: 6px; height: 11px; }
    .names { left: 12px; width: calc(100% - 24px); max-width: 420px; max-height: 40vh; overflow-y: auto; } .names button { height: auto; min-height: 48px; gap: 12px; } .names :is(img, .ev) { width: 32px; height: 32px; }
  }
  .names { position: absolute; z-index: 4; left: var(--side); bottom: calc(100% + 4px); width: min(320px, 100% - 2 * var(--side)); padding: 4px; }
  .names button { width: 100%; height: 32px; display: flex; align-items: center; gap: 8px; padding: 0 8px; border-radius: var(--item); }
  .names img { width: 22px; height: 22px; flex: none; } .names .ev { width: 22px; height: 22px; flex: none; display: grid; place-items: center; color: var(--secondary); } .names b { flex: none; font-weight: 500; } .names span { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: var(--t-second); color: var(--secondary); }
</style>
