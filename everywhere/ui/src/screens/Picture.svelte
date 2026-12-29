<script module lang="ts">
  // What is on screen, or nearly. One watcher for every picture, because there can be thousands.
  const seen = new WeakMap<Element, (on: boolean) => void>()
  const watcher = new IntersectionObserver(all => { for (const e of all) seen.get(e.target)?.(e.isIntersecting) }, { scrollMargin: '400px' } as IntersectionObserverInit)
  export function watched(change: (on: boolean) => void) {
    return (el: Element) => { let on = false; seen.set(el, now => { if (now !== on) change(on = now) }); watcher.observe(el); return () => { watcher.unobserve(el); seen.delete(el); if (on) change(false) } }
  }
  /** Lets a file be dragged away, to a folder or another app. */
  export const dragged = (file: Attachment, message: Message) => ({
    onmousedown: (e: MouseEvent) => {
      // The keyboard stays where it was.
      e.preventDefault()
      if (e.button !== 0 || message.local || file.gone) return
      const stop = new AbortController(), { signal } = stop
      addEventListener('mousemove', to => { if (!to.buttons) stop.abort(); else if (Math.hypot(to.x - e.x, to.y - e.y) > 6) { stop.abort(); void hilltop.drag(message.chat, message.id, file.id, file.name, isPicture(file)) } }, { signal })
      addEventListener('mouseup', () => stop.abort(), { signal })
    },
  })
</script>
<script lang="ts">
  import { isPicture, sizeText, waitsToBeAsked } from '../lib/files'
  import { files } from '../lib/files.svelte'
  import * as hilltop from '../lib/hilltop'
  import type { Attachment, Message } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import Wait from './Wait.svelte'

  /** One picture. Its place is kept from the start, so nothing moves when it arrives. `choice` is the one it shows, in a question, and `part` which question of several. */
  let { file, message, thread, words, choice, part }: { file: Attachment; message: Message; thread?: string; words?: string; choice?: number; part?: number } = $props()
  let tile = $state<HTMLElement>(), before: string | undefined
  // The one that was here until this one is ready.
  const src = $derived.by(() => (before = files.shown.get(file.id) ?? (message.local ? '/picture/' + file.id : before)))
  const how = $derived(files.states.get(file.id)), going = $derived(message.pending && !message.failed ? files.sending.get(file.id) : undefined)
  const away = $derived(files.viewing?.file === file.id && files.viewing.message === message.id && files.viewing.thread === thread && files.viewing.choice === choice && files.viewing.part === part && !!files.viewing.from)
  const visible = $derived.by(() => { const f = file, m = message; return watched(on => on ? files.appear(f, m) : files.leave(f)) })

  function press() {
    if (message.local) return
    if (src) files.viewing = { chat: message.chat, message: message.id, file: file.id, thread, choice, part, from: tile!.getBoundingClientRect(), within: tile!.closest('.box')?.getBoundingClientRect() }
    else files.show(file, message, true)
  }
</script>

<button bind:this={tile} {@attach visible} class={{ away, tall: (file.height ?? 0) > (file.width ?? 0) }} data-file={file.id} data-opens onclick={press} title={words || file.name} aria-label="Picture, {words || file.name}" {...dragged(file, message)}>
  {#if src}<img {src} alt="" decoding="async" draggable="false" onerror={e => ((e.currentTarget as HTMLElement).hidden = true)} />{/if}
  {#if going !== undefined}<span class="note"><Wait done={going} /></span>
  {:else if !src}
    {#if how?.kind === 'loading'}<span class="note"><Wait done={how.done} /></span>
    {:else if how}<span class="note"><Glyph name={how.kind === 'failed' ? 'again' : 'photo'} size={20} /><span class="words">{how.why}</span></span>
    {:else if waitsToBeAsked(file)}<span class="note"><Glyph name="down" size={20} /><span class="words">{sizeText(file.size)}</span></span>{/if}
  {/if}
</button>

<style>
  button { position: relative; display: block; width: 100%; height: 100%; overflow: hidden; border-radius: var(--row); background: var(--code); container-type: size; }
  /* A white picture on a white page still has an edge. */
  button::after { content: ''; position: absolute; inset: 0; border-radius: inherit; box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--ink), transparent 92%); }
  img { width: 100%; height: 100%; object-fit: cover; animation: come var(--quick) ease-out; } .tall img { object-position: top; }
  .away { opacity: 0; }
  .note { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 8px; padding: 12px; font-size: var(--t-second); color: var(--secondary); text-align: center; }
  .words { max-width: 220px; }
  @container (max-width: 120px) or (max-height: 90px) { .words { display: none; } }
  @keyframes come { from { opacity: 0; } }
</style>
