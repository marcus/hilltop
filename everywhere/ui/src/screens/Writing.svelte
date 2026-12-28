<script lang="ts">
  import { untrack } from 'svelte'
  import { Box } from '../lib/box'
  import { formats } from '../lib/formats'
  import { pasted } from '../lib/hilltop'
  import { phone } from '../lib/phone'
  import { store } from '../lib/store.svelte'
  import type { Format } from '../lib/typing'
  import FormatBar from './FormatBar.svelte'
  import LinkField from './LinkField.svelte'

  /** Words being written in the conversation itself. Enter is `done` and Esc is `cancel`. With `takes` it has the keyboard from the start. */
  let { text, write, done, cancel, turn, label, says, takes = false }: { text: string; write: (text: string) => void; done: () => void; cancel: () => void; turn: (by: number) => void; label: string; says?: string; takes?: boolean } = $props()

  let field = $state<HTMLElement>(), box = $state.raw<Box>()
  let on = $state.raw(new Set<Format>()), bare = $state(false)
  let shown = ''
  export const focus = () => box?.focus()

  $effect(() => {
    const made = new Box(field!, changed => {
      if (changed) write(shown = made.now.markdown)
      bare = (phone || !made.composing) && !made.now.length && made.now.lines[0]!.block.kind === 'text'
      const now = made.now.formats
      if (now.size !== on.size || [...now].some(f => !on.has(f))) on = now
    }, phone)
    box = made
    untrack(() => { shown = text; made.show(shown); if (takes) made.focus() })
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

  /** Takes in the word that is still being chosen, before something is done with the words. */
  export function finish() { if (phone) box?.finish(); box?.settle() }
  function save() { finish(); done() }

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

<div class="words rich" bind:this={field} contenteditable="true" role="textbox" tabindex="0" aria-multiline="true" aria-label={label} data-says={bare ? says : undefined} spellcheck={phone} onkeydown={key} onpaste={paste} oncontextmenu={menu}></div>
{#if phone && linking}<LinkField {...linking} done={linked} cancel={() => linked(undefined, false)} />{:else if phone}<FormatBar {on} {apply} />{/if}
{#if linking && !phone}<LinkField {...linking} done={linked} cancel={() => linked(undefined, false)} />{/if}

<style>
  .words { position: relative; max-height: min(260px, 45vh); overflow-y: auto; scrollbar-width: none; }
  .words[data-says]::before { content: attr(data-says); position: absolute; color: var(--secondary); pointer-events: none; }
</style>
