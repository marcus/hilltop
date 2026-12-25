<script lang="ts">
  import { untrack } from 'svelte'
  import { brief, isMe } from '../lib/chats'
  import { galleryOf, stretch, type Viewing } from '../lib/files'
  import { files, ready } from '../lib/files.svelte'
  import * as hilltop from '../lib/hilltop'
  import { store } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'
  import Wait from './Wait.svelte'

  // One picture, as large as the window allows. The arrow keys go to the next, and Esc goes back.
  const viewing = $derived(files.viewing!), all = $derived(galleryOf(store.messages, viewing))
  const at = $derived(all.findIndex(o => o.file.id === viewing.file && o.message.id === viewing.message)), it = $derived(all[at])
  let panel = $state<HTMLElement>(), stage = $state<HTMLElement>(), shown = $state<HTMLElement>()
  let width = $state(innerWidth), height = $state(innerHeight), open = $state(false), zoom = $state(1)
  let large = $state<string>(), problem = $state<string>()

  const shape = $derived({ width: it?.file.width ?? 1, height: it?.file.height ?? 1 }), narrow = $derived(width <= 640)
  // The small copy stands in until the large one is here. One that was cropped for the chat can't.
  const src = $derived(large ?? (it && Math.max(shape.width / shape.height, shape.height / shape.width) <= stretch ? files.shown.get(it.file.id) : undefined))
  const top = 56, fit = $derived.by(() => {
    const side = narrow ? 12 : 72, scale = Math.min(1, Math.max(width - 2 * side, 40) / shape.width, Math.max(height - 64 - (narrow ? 64 : 32), 40) / shape.height)
    return { width: Math.max(shape.width * scale, 1), height: Math.max(shape.height * scale, 1) }
  })
  /** How much closer shows the picture at its own size, or twice as large when it already is. */
  const closer = $derived(shape.width / fit.width > 1.2 ? shape.width / fit.width : 2)

  $effect(() => {
    const now = viewing, one = untrack(() => it)
    if (!one) { files.viewing = undefined; return }
    large = undefined; problem = undefined; zoom = 1
    void (async () => {
      try {
        const { url } = await hilltop.pictureOf(one.message.chat, one.message.id, one.file.id, true)
        await ready(url)
        if (files.viewing === now) large = url
      } catch (e) { if (files.viewing === now) problem = hilltop.problemOf(e).message }
    })()
    files.show(one.file, one.message, true)
  })
  // Someone took it back, or the chat is another one now.
  $effect(() => { if (!it) files.viewing = undefined })

  // It grows out of its place in the chat, from under the header, and goes back there.
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches
  function grow(from: Viewing, back: boolean): Animation | undefined {
    if (!from.from || still || !shown) return
    const to = shown.getBoundingClientRect(), t = from.from, w = from.within ?? new DOMRect(0, 0, width, height)
    const s = Math.max(t.width / to.width, t.height / to.height), x = t.left + t.width / 2 - (to.left + to.width / 2) * 1
    // A tall one shows its top in the chat.
    const y = to.height > to.width ? t.top - to.top - (to.height - to.height * s) / 2 : t.top + t.height / 2 - (to.top + to.height / 2)
    const cut = { left: Math.max(t.left, w.left), right: Math.min(t.right, w.right), top: Math.max(t.top, w.top), bottom: Math.min(t.bottom, w.bottom) }
    // The part that shows, in the picture's own measure.
    const px = to.left + to.width / 2 + x - to.width * s / 2, py = to.top + to.height / 2 + y - to.height * s / 2
    const inset = [cut.top - py, px + to.width * s - cut.right, py + to.height * s - cut.bottom, cut.left - px].map(n => `${Math.max(n / s, 0)}px`).join(' ')
    const small = { transform: `translate(${x}px, ${y}px) scale(${s})`, clipPath: `inset(${inset} round ${12 * store.look.round / s}px)` }, whole = { transform: 'none', clipPath: 'inset(0px round 0px)' }
    return shown.animate(back ? [whole, small] : [small, whole], { duration: 240, easing: 'cubic-bezier(0.2, 0.8, 0.2, 1)', fill: back ? 'forwards' : 'none' })
  }
  $effect(() => {
    const before = document.activeElement as HTMLElement | null
    panel!.focus({ preventScroll: true })
    untrack(() => { grow(viewing, false); open = true })
    return () => before?.isConnected && before.focus({ preventScroll: true })
  })
  function close() {
    if (!open) return
    open = false
    const v = viewing
    if (zoom > 1) { zoom = 1 }
    const going = grow(v, true)
    if (going) going.onfinish = () => (files.viewing = undefined); else files.viewing = undefined
  }
  function go(by: number) { const to = all[at + by]; if (to) files.viewing = { chat: viewing.chat, thread: viewing.thread, message: to.message.id, file: to.file.id } }

  function closeIn(to: number, e?: { clientX: number; clientY: number }) {
    if (!stage || !shown) return
    to = Math.min(Math.max(to, 1), Math.max(closer * 2, 4))
    const r = shown.getBoundingClientRect(), s = stage.getBoundingClientRect(), cx = e?.clientX ?? s.left + s.width / 2, cy = e?.clientY ?? s.top + s.height / 2
    const px = Math.min(Math.max((cx - r.left) / r.width, 0), 1), py = Math.min(Math.max((cy - r.top) / r.height, 0), 1)
    zoom = to
    // The point under the pointer stays there.
    requestAnimationFrame(() => { if (!stage || !shown) return; const n = shown.getBoundingClientRect(); stage.scrollLeft += n.left + px * n.width - cx; stage.scrollTop += n.top + py * n.height - cy })
  }
  function key(e: KeyboardEvent) {
    if (store.menu) return
    const k = e.key, onButton = e.target instanceof HTMLButtonElement
    if (e.ctrlKey && k === 's' && it) void files.save(it.file, it.message)
    else if (e.ctrlKey && k === 'c' && it) void files.copy(it.file, it.message)
    else if (e.ctrlKey && k === 'q') void store.quit()
    else if (e.ctrlKey || e.altKey || e.metaKey) return
    else if (k === 'ArrowLeft') go(-1)
    else if (k === 'ArrowRight') go(1)
    else if (k === '+' || k === '=') closeIn(zoom * 1.5)
    else if (k === '-') closeIn(zoom / 1.5)
    else if (k === '0') closeIn(1)
    else if (k === 'Escape' || k === ' ' && !onButton) close()
    else if (k === 'Tab') {
      const stops = [...panel!.querySelectorAll('button')], i = stops.indexOf(document.activeElement as HTMLButtonElement)
      stops[(i + (e.shiftKey ? (i < 0 ? 0 : -1) : 1) + stops.length) % stops.length]?.focus()
    } else return
    e.preventDefault(); e.stopPropagation()
  }
  function menu(e: MouseEvent) {
    e.preventDefault()
    if (it) store.menu = { x: e.clientX, y: e.clientY, items: files.choices(it.file, it.message).slice(1) }
  }
</script>

<svelte:window bind:innerWidth={width} bind:innerHeight={height} onkeydowncapture={key} />
<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions, a11y_no_static_element_interactions -->
<div class={['viewer', { open, narrow }]} role="dialog" aria-modal="true" aria-label="Picture" tabindex="-1" bind:this={panel} oncontextmenu={menu}>
  {#if it}
    <div class="back"></div>
    <div class={['stage', { zoomed: zoom > 1 }]} style:top="{top}px" bind:this={stage} onclick={e => { if (!shown?.contains(e.target as Node)) close() }} onwheel={e => { if (e.ctrlKey) { e.preventDefault(); closeIn(zoom * Math.exp(-e.deltaY / 300), e) } }}>
      <div class="middle">
        <div class="picture" bind:this={shown} style:width="{fit.width * zoom}px" style:height="{fit.height * zoom}px" ondblclick={e => closeIn(zoom > 1.01 ? 1 : closer, e)}>
          {#if src}<img {src} alt="Picture, {it.file.name}" decoding="sync" draggable="false" />{:else if problem}<p>{problem}</p>{:else}<Wait />{/if}
        </div>
      </div>
    </div>
    {const saved = $derived(files.saved.has(it.file.id)), state = $derived(files.states.get(it.file.id))}
    <header>
      <div class="about"><b class="line">{it.file.name}</b>{#if state?.kind === 'failed' && src}<small class="line failed" role="alert">{state.why}</small>{:else}<small class="line">{[it.message.from && (isMe(it.message.from) ? 'You' : it.message.from.name), brief(it.message.at, store.now)].filter(Boolean).join(', ')}</small>{/if}</div>
      <div class="tools">
        <button class="tool" aria-label="Copy" title="Copy" onclick={() => files.copy(it.file, it.message)}><Glyph name="copy" /></button>
        <button class="tool" aria-label={saved ? 'Saved to Downloads' : 'Save to Downloads'} title={saved ? 'Saved to Downloads' : 'Save to Downloads'} onclick={() => files.save(it.file, it.message)}><Glyph name={saved ? 'check' : 'save'} /></button>
        <button class="tool" aria-label="Close" title="Close" onclick={close}><Glyph name="close" /></button>
      </div>
    </header>
    {#if at > 0}<button class="round step" aria-label="Previous Picture" title="Previous Picture" onclick={() => go(-1)}><Glyph name="back" size={16} /></button>{/if}
    {#if at < all.length - 1}<button class="round step next" aria-label="Next Picture" title="Next Picture" onclick={() => go(1)}><Glyph name="forward" size={16} /></button>{/if}
  {/if}
</div>

<style>
  .viewer { position: fixed; z-index: 25; inset: 0; } .viewer:focus { outline: 0; }
  .back { position: absolute; inset: 0; background: var(--page); }
  .back, header, .step { opacity: 0; transition: opacity 0.24s ease-out; } .open > .back, .open > header, .open > .step { opacity: 1; }
  .stage { position: absolute; inset: 0; overflow: hidden; display: flex; } .zoomed { overflow: auto; }
  .middle { margin: auto; }
  .picture { display: grid; place-items: center; background: var(--code); will-change: transform; }
  img { width: 100%; height: 100%; } p { padding: 16px; color: var(--secondary); text-align: center; }
  header { position: absolute; inset: 0 0 auto; height: 56px; pointer-events: none; }
  .about { height: 100%; display: grid; align-content: center; justify-items: center; gap: 1px; padding: 0 150px; }
  .narrow .about { justify-items: start; padding: 0 132px 0 16px; }
  .about > * { max-width: 100%; } b { font-weight: 500; } small { font-size: var(--t-detail); color: var(--secondary); } .failed { color: var(--alert); }
  .tools { position: absolute; right: 16px; top: 10px; display: flex; gap: 4px; pointer-events: auto; } .narrow .tools { right: 10px; }
  .tool { width: 36px; height: 36px; display: grid; place-items: center; border-radius: var(--pill); } .tool:hover { background: var(--control); }
  .step { position: absolute; left: 16px; top: calc(50% + 10px); } .next { left: auto; right: 16px; }
  .narrow .step { top: auto; bottom: 14px; }
</style>
