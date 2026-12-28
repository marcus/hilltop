<script lang="ts">
  import { untrack } from 'svelte'
  import { Box } from '../lib/box'
  import { placeOf } from '../lib/chats'
  import { formats } from '../lib/formats'
  import { pasted } from '../lib/hilltop'
  import { closes } from '../lib/back'
  import { phone } from '../lib/phone'
  import { stays } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { Message } from '../lib/types'
  import type { Format } from '../lib/typing'
  import FormatBar from './FormatBar.svelte'
  import LinkField from './LinkField.svelte'

  /** The words of a message you're editing, in their own place. Enter saves them and Esc leaves the message as it was. */
  let { message, thread, turn }: { message: Message; thread?: string; turn: (by: number) => void } = $props()
  const place = $derived(placeOf(message.chat, thread))
  const text = $derived(store.editText(message))
  const blank = $derived(!text.trim())

  let field = $state<HTMLElement>(), box = $state.raw<Box>()
  let on = $state.raw(new Set<Format>())
  let shown = ''
  const focus = () => box?.focus()

  $effect(() => {
    const made = new Box(field!, changed => {
      if (changed) store.writeEdit(message, shown = made.now.markdown)
      const now = made.now.formats
      if (now.size !== on.size || [...now].some(f => !on.has(f))) on = now
    }, phone)
    box = made
    untrack(() => { shown = text; made.show(shown); made.focus() })
    return made.listen()
  })
  $effect(() => {
    const words = text, made = box
    if (made) untrack(() => { if (words !== shown) { shown = words; made.show(words) } })
  })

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
  function apply(f: Format) { if (f === 'link') link(); else { box?.do(w => w.apply(f)); focus() } }

  if (phone) $effect(() => closes(cancel))
  function save() { if (phone) box?.finish(); box?.settle(); void store.saveEdit(place) }
  function cancel() { store.cancelEdit(place) }

  function key(e: KeyboardEvent) {
    if (!box || e.isComposing || e.keyCode === 229) return
    box.settle(); box.look()
    const plain = !e.ctrlKey && !e.altKey && !e.metaKey
    if (e.key === 'Enter' && (e.ctrlKey || !phone && !e.shiftKey && !e.altKey && !box.w.isInCode)) { e.preventDefault(); e.stopPropagation(); if (!e.repeat) save() }
    else if (e.key.toLowerCase() === 'k' && e.ctrlKey && !e.shiftKey && !e.altKey && (box.w.from !== box.w.to || box.w.linkHere)) { e.preventDefault(); e.stopPropagation(); link() }
    else if (box.key(e)) { e.preventDefault(); e.stopPropagation() }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); cancel() }
    else if ((e.key === 'PageUp' || e.key === 'PageDown') && plain) { e.preventDefault(); e.stopPropagation(); turn(e.key === 'PageUp' ? -1 : 1) }
  }
  function paste(e: ClipboardEvent) { e.preventDefault(); if (e.clipboardData) box?.paste(e.clipboardData) }
  function menu(e: MouseEvent) {
    if (phone) { e.stopPropagation(); return }
    e.preventDefault(); e.stopPropagation()
    if (!box) return
    const { from, to } = box.w, some = from !== to, r = field!.getBoundingClientRect(), keys = !e.clientX && !e.clientY, act = (what: string) => () => { focus(); document.execCommand(what) }
    store.menu = { x: keys ? r.left : e.clientX, y: keys ? r.top : e.clientY, items: [
      { name: 'Cut', key: 'Ctrl X', off: !some, go: act('cut') }, { name: 'Copy', key: 'Ctrl C', off: !some, go: act('copy') },
      { name: 'Paste', key: 'Ctrl V', go: async () => { const words = await pasted(); focus(); if (words) box?.pasteWords(words) } },
      { name: 'Paste and Match Style', key: 'Ctrl Shift V', go: async () => { const words = await pasted(); focus(); box?.do(w => w.pastePlain(words)) } },
      { name: 'Format', items: formats.map(f => ({ name: f.of === 'link' ? 'Link…' : f.name, key: f.key, on: on.has(f.of), line: f.of === 'bullets' || f.of === 'code', go: () => apply(f.of) })) },
      { name: 'Select All', key: 'Ctrl A', line: true, go: () => { focus(); box?.do(w => w.selectAll()) } },
    ] }
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class={['edit', { thread: !!thread }]} onkeydown={e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); cancel() } }}>
  <div class="words rich" bind:this={field} contenteditable="true" role="textbox" tabindex="0" aria-multiline="true" aria-label="Edit Message" spellcheck={phone} onkeydown={key} onpaste={paste} oncontextmenu={menu}></div>
  {#if phone && linking}<LinkField {...linking} done={linked} cancel={() => linked(undefined, false)} />{:else if phone}<FormatBar {on} {apply} />{/if}
  <div class="actions">
    <button class="act" onmousedown={stays} onclick={cancel}>Cancel</button>
    <button class="act first" disabled={blank} onmousedown={stays} onclick={save}>Save</button>
  </div>
</div>
{#if linking && !phone}<LinkField {...linking} done={linked} cancel={() => linked(undefined, false)} />{/if}

<style>
  /* The words stay in their column. In a narrow place the box has the margin too, where a message has its button. */
  .edit { margin-left: -12px; padding: 8px 12px; border-radius: var(--row); background: var(--page); box-shadow: inset 0 0 0 1px var(--outline); display: grid; gap: 6px; }
  .edit.thread { margin-right: -32px; }
  @container (max-width: 409px) { .edit { margin-right: -32px; } }
  :global(.phone) .edit { margin: 0; padding: 10px 12px; } :global(.phone) .edit > :global(.bar) { margin: 0 -12px; } :global(.phone) .actions .act { height: auto; min-height: 48px; padding: 8px 20px; }
  .words { max-height: min(260px, 45vh); overflow-y: auto; scrollbar-width: none; }
  .actions { display: flex; justify-content: flex-end; gap: 8px; }
  .actions .act { min-height: 28px; height: 28px; padding: 0 12px; font-size: var(--t-control); white-space: nowrap; }
</style>
