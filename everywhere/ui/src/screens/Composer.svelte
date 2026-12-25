<script lang="ts">
  import { untrack } from 'svelte'
  import { Box } from '../lib/box'
  import { canPause, others, ownership, placeOf } from '../lib/chats'
  import { formats } from '../lib/formats'
  import { pasted } from '../lib/hilltop'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { files } from '../lib/files.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import type { Format } from '../lib/typing'
  import Attach from './Attach.svelte'
  import FormatBar from './FormatBar.svelte'
  import Glyph from './Glyph.svelte'
  import LinkField from './LinkField.svelte'
  import PauseAgents from './PauseAgents.svelte'
  import Tray from './Tray.svelte'

  /** `up` goes to what was said, `out` is what Esc does, and `turn` pages through the conversation. */
  let { chat, thread, up, out, turn }: { chat: Chat; thread?: string; up: () => void; out: () => void; turn: (by: number) => void } = $props()
  const place = $derived(placeOf(chat.id, thread)), says = $derived(thread ? 'Reply' : 'Message'), problem = $derived(store.problemIn(thread))
  const text = $derived(store.drafts[place] ?? ''), paused = $derived(chat.agents_paused === true)
  export const focus = () => box?.focus()

  // The box has the words, and the draft follows. Only someone else's change to the draft goes the other way.
  let field = $state<HTMLElement>(), box = $state.raw<Box>()
  let on = $state.raw(new Set<Format>()), bare = $state(true), typed = $state<string>()
  let shown = '', at = ''
  $effect(() => {
    const made = new Box(field!, changed => {
      if (changed) store.write(at, shown = made.w.markdown)
      const now = made.w.formats
      if (now.size !== on.size || [...now].some(f => !on.has(f))) on = now
      bare = !made.composing && !made.w.length && ![...now].some(f => blocks.has(f))
      const name = made.composing ? undefined : made.w.mention?.name
      if (name !== typed) { typed = name; choice = 0; if (name === undefined) refused = undefined }
    })
    box = made
    return made.listen()
  })
  const blocks = new Set<Format>(['bullets', 'numbers', 'quote', 'codeBlock'])
  $effect(() => {
    const words = text, here = place, made = box
    // What was sent may have been nothing but a list with nothing in it.
    const { places } = store.sends
    if (made) untrack(() => { if (here !== at || words !== shown || !words && !made.w.length && places.includes(here)) { at = here; shown = words; made.show(words) } })
  })

  // Finishing a name after @.
  let choice = $state(0), refused = $state<string>()
  const found = $derived.by(() => {
    if (typed === undefined || typed === refused) return []
    const t = typed.toLowerCase(), all = others(chat).filter(m => m.name.toLowerCase().startsWith(t))
    return all.some(m => m.name.toLowerCase() === t) ? [] : all.slice(0, 6)
  })
  function finish(name: string) { box?.do(w => { const m = w.mention; if (m) w.insert(`@${name} `, m.from, w.to) }); focus() }

  // The words a link is for stay marked while its address is typed.
  let linking = $state.raw<{ address: string; exists: boolean; near: DOMRect }>()
  function link() {
    if (!box || box.composing) return
    box.settle()
    const { from, to } = box.w.linkTarget, here = box.w.linkHere
    if (typeof Highlight === 'function') CSS.highlights.set('linking', new Highlight(box.range(from, to)))
    linking = { address: here?.address ?? '', exists: !!here, near: box.rect(from, to) }
  }
  function linked(address?: string, take = true) { CSS.highlights?.delete('linking'); linking = undefined; if (take) box?.do(w => w.setLink(address)); focus() }
  function apply(f: Format) { if (f === 'link') link(); else { box?.do(w => w.apply(f)); focus() } }

  /** Your words set off from where the last line of them ends. A box that shows only some of them is no place for all to come from. */
  function send() {
    box?.settle()
    const f = field!, r = f.getBoundingClientRect(); sent = true
    void store.send(thread, f.scrollHeight > f.clientHeight + 1 ? undefined : { x: r.left + 16, y: r.bottom - 6 })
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
      if (e.key === 'Enter' || e.key === 'Tab') { finish(found[choice]!.name); e.preventDefault(); return }
      if (e.key === 'Escape') { refused = typed; e.preventDefault(); e.stopPropagation(); return }
    }
    // A key that is held down was meant for something else.
    if (e.key === 'Enter' && (e.ctrlKey || !e.shiftKey && !e.altKey && !box.w.isInCode)) { e.preventDefault(); if (!e.repeat) send() }
    else if (e.key.toLowerCase() === 'k' && e.ctrlKey && !e.shiftKey && !e.altKey && (box.w.from !== box.w.to || box.w.linkHere)) { e.preventDefault(); e.stopPropagation(); link() }
    else if (box.key(e)) { e.preventDefault(); e.stopPropagation() }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); out() }
    else if (e.key === 'ArrowUp' && !box.w.length && plain) { e.preventDefault(); up() }
    else if ((e.key === 'PageUp' || e.key === 'PageDown') && plain) { e.preventDefault(); turn(e.key === 'PageUp' ? -1 : 1) }
  }
  function paste(e: ClipboardEvent) { e.preventDefault(); if (e.clipboardData && !files.paste(place, e.clipboardData)) box?.paste(e.clipboardData) }

  function menu(e: MouseEvent) {
    e.preventDefault()
    if (!box) return
    const { from, to } = box.w, some = from !== to, r = field!.getBoundingClientRect(), keys = !e.clientX && !e.clientY, act = (what: string) => () => { focus(); document.execCommand(what) }
    store.menu = { x: keys ? r.left : e.clientX, y: keys ? r.top : e.clientY, items: [
      { name: 'Cut', key: 'Ctrl X', off: !some, go: act('cut') }, { name: 'Copy', key: 'Ctrl C', off: !some, go: act('copy') },
      { name: 'Paste', key: 'Ctrl V', go: async () => { const words = await files.pasteFrom(place); focus(); if (words) box?.pasteWords(words) } },
      { name: 'Paste and Match Style', key: 'Ctrl Shift V', go: async () => { const words = await pasted(); focus(); box?.do(w => w.pastePlain(words)) } },
      { name: 'Format', items: formats.map(f => ({ name: f.of === 'link' ? 'Link…' : f.name, key: f.key, on: on.has(f.of), line: f.of === 'bullets' || f.of === 'code', go: () => apply(f.of) })) },
      { name: 'Select All', key: 'Ctrl A', line: true, go: () => { focus(); box?.do(w => w.selectAll()) } },
    ] }
  }
  const still = (e: MouseEvent) => e.preventDefault()
</script>

<footer>
  {#if found.length}
    <div class="names floats" role="listbox" aria-label="Members">
      {#each found as m, i (idOf(m))}
        {const f = $derived(faceOf(chat, m))}
        <button class={{ chosen: i === choice }} role="option" aria-selected={i === choice} onmousedown={still} onclick={() => finish(m.name)}><img src={picture(f.icon, f.kind)} alt="" decoding="sync" /><b>{m.name}</b><span>{ownership(m)}</span></button>
      {/each}
    </div>
  {/if}
  {#if problem}<p class="problem" role="alert">{problem}</p>{/if}
  <div class={['surface', { writing: store.watching, paused }]}>
    <Tray {place} {focus} />
    <div class={['words', { sent }]} bind:this={field} contenteditable="true" role="textbox" tabindex="0" aria-multiline="true" aria-label={says} data-says={bare ? says : undefined} spellcheck="false" onkeydown={key} onpaste={paste} oncontextmenu={menu} onblur={() => (typed = undefined)}></div>
    <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
    <div class="tools" onclick={e => { if (e.target === e.currentTarget) focus() }}>
      <Attach {place} />
      <FormatBar {on} {apply} />
      <span class="gap"></span>
      {#if !thread && canPause(chat)}<PauseAgents {chat} />{/if}
      {#key place}<button class="send" disabled={!text.trim() && !files.has(place)} onmousedown={still} onclick={send} aria-label="Send" title="Send"><Glyph name="send" size={16} /></button>{/key}
    </div>
  </div>
  {#if thread}<label><input type="checkbox" checked={store.also.has(place)} onchange={e => { store.sendAlso(place, e.currentTarget.checked); focus() }} />Also send to chat</label>{/if}
</footer>
{#if linking}<LinkField {...linking} done={linked} cancel={() => linked(undefined, false)} />{/if}

<style>
  footer { position: relative; padding: 4px var(--side) 16px; }
  .surface { border-radius: calc(24px * var(--round)); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--outline), var(--page) 55%); }
  /* The line is only strong while someone writes here. */
  .writing:focus-within { box-shadow: inset 0 0 0 1px var(--outline); }
  .paused, .paused:focus-within { background: color-mix(in srgb, var(--accent) 7%, transparent); box-shadow: inset 0 0 0 1px var(--accent); }
  .tools { container: tools / inline-size; display: flex; align-items: center; gap: 4px; padding: 0 8px 8px; font-size: var(--t-control); cursor: text; }
  .tools > :global(*) { cursor: default; }
  .gap { margin-left: auto; }
  .send { width: 28px; height: 28px; flex: none; display: grid; place-items: center; margin-left: 4px; border-radius: calc(14px * var(--round)); position: relative; background: var(--control); color: var(--on-button); transition: color 0.24s ease-out; }
  /* Fills from the middle once there is something to send. */
  .send::before { content: ''; position: absolute; inset: 0; background: var(--button); border-radius: inherit; transition: scale 0.24s ease-out; } .send > :global(*) { position: relative; }
  .send:disabled { color: var(--secondary); } .send:disabled::before { scale: 0; }
  .send:active { transform: scale(0.96); }

  /* As the words look in the message they become. In a small window it scrolls sooner, so the conversation keeps its half. */
  .words { position: relative; max-height: min(220px, 40vh); overflow-y: auto; scrollbar-width: none; padding: 12px 16px 6px; font-size: var(--t-message); line-height: 1.45; white-space: pre-wrap; overflow-wrap: anywhere; cursor: text; user-select: text; -webkit-user-select: text; tab-size: 4; }
  .words[data-says]::before { content: attr(data-says); position: absolute; color: var(--secondary); pointer-events: none; }
  .sent[data-says]::before { animation: appear 0.16s ease-out 0.08s backwards; }
  @keyframes appear { from { opacity: 0; } }
  .words :global {
    .b { font-weight: 600; } .i { font-style: italic; } .s { text-decoration: line-through; } .a { color: var(--accent); text-decoration: var(--link-line); } .s.a { text-decoration: line-through; }
    .c { font-family: ui-monospace, monospace; font-size: var(--t-code); background: var(--code); border-radius: calc(4px * var(--round)); padding: 1px 3px; margin: 0 -1px; }
    .l { position: relative; }
    .heading { font-size: var(--t-heading); font-weight: 600; } .heading .b { font-weight: 700; }
    .bullet, .number { padding-left: calc(var(--deep) * 1.2em + var(--mark) + 8px); margin-top: 4px; } .bullet:first-child, .number:first-child { margin-top: 0; }
    .bullet::before, .number::before { content: attr(data-mark); position: absolute; left: calc(var(--deep) * 1.2em); width: var(--mark); text-align: right; font-variant-numeric: tabular-nums; white-space: pre; color: var(--secondary); }
    .quote { padding-left: 1.17em; color: var(--secondary); }
    .quote.first::before { content: '“'; position: absolute; left: 0; font-size: 1.3em; line-height: 1.1; font-weight: 600; }
    .l + .quote.first, .l + .heading.first { margin-top: 4px; }
    .code { padding: 0 14px; font-family: ui-monospace, monospace; font-size: var(--t-code); line-height: 1.4; background: var(--code); }
    .code.first { padding-top: 9px; border-radius: var(--block) var(--block) 0 0; } .code.last { padding-bottom: 9px; border-radius: 0 0 var(--block) var(--block); } .code.first.last { border-radius: var(--block); }
    .l + .code.first { margin-top: 6px; } .code.last + .l { margin-top: 6px; }
  }
  :global(::highlight(linking)) { background-color: var(--selection); color: var(--selection-ink); }

  label { width: max-content; display: flex; align-items: center; gap: 7px; margin: 8px 0 -4px 4px; font-size: var(--t-second); }
  input { appearance: none; width: 15px; height: 15px; margin: 0; display: grid; place-items: center; border-radius: calc(4px * var(--round)); box-shadow: inset 0 0 0 1px var(--outline); }
  input:checked { background: var(--button); box-shadow: none; }
  input:checked::after { content: ''; width: 4px; height: 8px; margin-top: -2px; border: solid var(--on-button); border-width: 0 1.5px 1.5px 0; transform: rotate(45deg); }
  .problem { padding: 0 4px 6px; font-size: var(--t-second); color: var(--alert); }
  .names { position: absolute; z-index: 4; left: var(--side); bottom: calc(100% + 4px); width: min(320px, 100% - 2 * var(--side)); padding: 4px; }
  .names button { width: 100%; height: 32px; display: flex; align-items: center; gap: 8px; padding: 0 8px; border-radius: var(--item); }
  .names img { width: 22px; height: 22px; } .names b { font-weight: 500; } .names span { font-size: var(--t-second); color: var(--secondary); }
</style>
