<script lang="ts">
  import { flushSync, untrack } from 'svelte'
  import { closes } from '../lib/back'
  import { brief, isMe } from '../lib/chats'
  import { galleryOf, stretch, type Viewing } from '../lib/files'
  import { files, ready } from '../lib/files.svelte'
  import { Pair } from '../lib/finger'
  import { said } from '../lib/markdown'
  import * as hilltop from '../lib/hilltop'
  import { reactions } from '../lib/reactions.svelte'
  import { markup } from '../lib/markup.svelte'
  import { grown, still } from '../lib/motion'
  import { android, phone } from '../lib/phone'
  import { canAnswer, chooses, marksOf, partOf } from '../lib/questions'
  import { questions } from '../lib/questions.svelte'
  import { room } from '../lib/room.svelte'
  import { store } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'
  import Wait from './Wait.svelte'
  import Words from './Words.svelte'

  // One picture, as large as the window allows. The arrow keys go to the next, and Esc goes back.
  const viewing = $derived(files.viewing!), all = $derived(galleryOf(store.messages, viewing))
  const at = $derived(all.findIndex(o => o.file.id === viewing.file && o.message.id === viewing.message && o.choice === viewing.choice)), it = $derived(all[at])
  let panel = $state<HTMLElement>(), stage = $state<HTMLElement>(), shown = $state<HTMLElement>()
  const width = $derived(room.width), height = $derived(room.height)
  let open = $state(false), zoom = $state(1)
  let large = $state<string>(), problem = $state<string>()
  // One of the choices of a question. It can be chosen from here, with the others a key or a swipe away.
  const nth = $derived(it?.choice ?? -1), question = $derived(nth < 0 || !it?.message.question ? undefined : partOf(it.message.question, viewing.part)), choice = $derived(question?.choices?.[nth]), its = $derived(it && store.chat(it.message.chat))
  const can = $derived(!!choice && !!its && !!it && canAnswer(its, it.message)), chosen = $derived(!!question && !!it && marksOf(question, questions.draft(it.message, viewing.part)).includes(nth))
  const from = $derived(it?.message.from), about = $derived(choice?.about || (choice?.suggested && from ? isMe(from) ? 'You suggest this' : `${from.name} suggests this` : ''))
  let foot = $state(0)
  function choose() {
    if (!it || it.choice === undefined) return
    questions.press(it.message, it.choice, viewing.part)
    // Where several can be chosen you may want another one.
    if (!question?.several && !chosen) close()
  }

  const shape = $derived({ width: it?.file.width ?? 1, height: it?.file.height ?? 1 }), narrow = $derived(width <= 640)
  // The small copy stands in until the large one is here. One that was cropped for the chat can't.
  const src = $derived(large ?? (it && Math.max(shape.width / shape.height, shape.height / shape.width) <= stretch ? files.shown.get(it.file.id) : undefined))
  const top = $derived(56 + room.top), fit = $derived.by(() => {
    const side = phone ? 0 : narrow ? 12 : 72, scale = Math.min(1, Math.max(width - 2 * side, 40) / shape.width, Math.max(height - 8 - top - (narrow || phone ? 64 : 32) - (foot ? foot + (narrow || phone ? 0 : 8) : 0) - room.bottom, 40) / shape.height)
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
  function grow(from: Viewing, back: boolean): Animation | undefined {
    if (!from.from || still() || !shown) return
    // A tall one shows its top in the chat.
    const [small, whole] = grown(shown, from.from, from.within ?? new DOMRect(0, 0, width, height), 12 * store.look.round, shape.height > shape.width)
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
  function go(by: number) { const to = all[at + by]; if (to) files.viewing = { chat: viewing.chat, thread: viewing.thread, message: to.message.id, file: to.file.id, choice: to.choice, part: viewing.part } }

  function closeIn(to: number, e?: { clientX: number; clientY: number }) {
    if (!stage || !shown) return
    to = Math.min(Math.max(to, 1), Math.max(closer * 2, 4))
    const r = shown.getBoundingClientRect(), s = stage.getBoundingClientRect(), cx = e?.clientX ?? s.left + s.width / 2, cy = e?.clientY ?? s.top + s.height / 2
    const px = Math.min(Math.max((cx - r.left) / r.width, 0), 1), py = Math.min(Math.max((cy - r.top) / r.height, 0), 1)
    zoom = to
    // The point under the pointer stays there.
    const keep = () => { if (!stage || !shown) return; const n = shown.getBoundingClientRect(); stage.scrollLeft += n.left + px * n.width - cx; stage.scrollTop += n.top + py * n.height - cy }
    if (phone) { flushSync(); keep() } else requestAnimationFrame(keep)
  }

  // By finger: two make it larger, one moves a large one, and otherwise goes to the next to the side, or puts it away downwards.
  const pair = new Pair()
  let middle = $state<HTMLElement>(), one: { x: number; y: number; way?: 'pan' | 'side' | 'down'; lastX: number; lastY: number; at: number; vx: number; vy: number } | undefined, throws = 0
  let faded = $state(1)
  if (phone) $effect(() => closes(close))
  const put = (x: number, y: number) => { middle!.style.transform = x || y ? `translate(${x}px, ${y}px) scale(${1 - Math.min(y / 1600, 0.3)})` : '' }
  function press(e: PointerEvent) {
    if (e.pointerType !== 'touch' || !open || markup.open) return
    pair.down(e); cancelAnimationFrame(throws); stage!.setPointerCapture(e.pointerId)
    if (pair.two) { one = undefined; put(0, 0); faded = 1; return }
    one = { x: e.clientX, y: e.clientY, lastX: e.clientX, lastY: e.clientY, at: e.timeStamp, vx: 0, vy: 0 }
  }
  function moves(e: PointerEvent) {
    if (e.pointerType !== 'touch') return
    const two = pair.move(e)
    if (two) { closeIn(zoom * two.by, two); stage!.scrollLeft -= two.x; stage!.scrollTop -= two.y; return }
    if (!one) return
    const x = e.clientX - one.x, y = e.clientY - one.y, dx = e.clientX - one.lastX, dy = e.clientY - one.lastY, dt = Math.max(e.timeStamp - one.at, 1)
    if (!one.way) { if (Math.hypot(x, y) < 8) return; one.way = zoom > 1.01 ? 'pan' : Math.abs(x) > Math.abs(y) ? 'side' : 'down' }
    one.vx = 0.6 * one.vx + 0.4 * dx / dt; one.vy = 0.6 * one.vy + 0.4 * dy / dt; one.lastX = e.clientX; one.lastY = e.clientY; one.at = e.timeStamp
    if (one.way === 'pan') { stage!.scrollLeft -= dx; stage!.scrollTop -= dy }
    // There is nothing further that way.
    else if (one.way === 'side') put(all[at - Math.sign(x)] ? x : x / 4, 0)
    else { put(0, Math.max(0, y)); faded = 1 - Math.min(Math.max(0, y) / 500, 0.7) }
  }
  function lets(e: PointerEvent) {
    if (e.pointerType !== 'touch') return
    const two = pair.two, was = one
    pair.up(e); one = undefined
    if (two || !was?.way) return
    const x = e.clientX - was.x, y = e.clientY - was.y, fast = e.type === 'pointerup' && e.timeStamp - was.at < 80
    if (was.way === 'pan') {
      let { vx, vy } = fast ? was : { vx: 0, vy: 0 }, last = performance.now()
      const slow = (now: number) => { const dt = now - last; last = now; stage!.scrollLeft -= vx * dt; stage!.scrollTop -= vy * dt; const less = Math.exp(-dt / 325); vx *= less; vy *= less; if (stage && Math.hypot(vx, vy) > 0.02) throws = requestAnimationFrame(slow) }
      if (vx || vy) throws = requestAnimationFrame(slow)
      return
    }
    const by = -Math.sign(x), ease = { duration: 200, easing: 'cubic-bezier(0.2, 0.8, 0.2, 1)' }
    if (was.way === 'side' && all[at + by] && (Math.abs(x) > width / 3 || fast && was.vx * -by > 0.4)) {
      const from = middle!.style.transform, there = () => { put(0, 0); go(by); flushSync(); if (!still()) middle?.animate([{ transform: `translateX(${by * width}px)` }, { transform: 'none' }], ease) }
      if (still()) there(); else middle!.animate([{ transform: from }, { transform: `translateX(${-by * width}px)` }], { ...ease, duration: 120 }).onfinish = there
      return
    }
    if (was.way === 'down' && (y > height / 5 || fast && was.vy > 0.6)) { close(); return }
    if (!still()) middle!.animate([{ transform: middle!.style.transform }, { transform: 'none' }], ease)
    put(0, 0); faded = 1
  }
  /** Goes on from the picture as it shows. It isn't here while it's drawn on. */
  function markUp() { if (it) void markup.sent(it.file, it.message, src, shown?.getBoundingClientRect()) }
  function key(e: KeyboardEvent) {
    if (store.menu || markup.open) return
    const k = e.key, onButton = e.target instanceof HTMLButtonElement
    if (e.ctrlKey && e.shiftKey && k.toLowerCase() === 'm') markUp()
    else if (e.ctrlKey && k === 's' && it) void files.save(it.file, it.message)
    else if (e.ctrlKey && k === 'c' && it) void files.copy(it.file, it.message)
    else if (e.ctrlKey && k === 'w') void hilltop.closeWindow()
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

<svelte:window onkeydowncapture={key} />
<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions, a11y_no_static_element_interactions -->
<div class={['viewer', { open, narrow }]} role="dialog" aria-modal="true" aria-label="Picture" tabindex="-1" bind:this={panel} oncontextmenu={menu}>
  {#if it}
    <div class="back" style:opacity={open && faded < 1 ? faded : undefined}></div>
    <div class={['stage', { zoomed: zoom > 1 }]} style:top="{top}px" style:--choose="{foot}px" bind:this={stage} onpointerdown={press} onpointermove={moves} onpointerup={lets} onpointercancel={lets} onclick={e => { if (!shown?.contains(e.target as Node)) close() }} onwheel={e => { if (e.ctrlKey) { e.preventDefault(); closeIn(zoom * Math.exp(-e.deltaY / 300), e) } }}>
      <div class="middle" bind:this={middle}>
        <div class="picture" bind:this={shown} style:width="{fit.width * zoom}px" style:height="{fit.height * zoom}px" style:visibility={markup.open ? 'hidden' : undefined} ondblclick={e => closeIn(zoom > 1.01 ? 1 : closer, e)}>
          {#if src}<img {src} alt="Picture, {it.file.name}" decoding="sync" draggable="false" />{:else if problem}<p>{problem}</p>{:else}<Wait />{/if}
        </div>
      </div>
    </div>
    {const saved = $derived(files.saved.has(it.file.id)), state = $derived(files.states.get(it.file.id))}
    <header>
      <div class="about"><b class="line">{choice ? said(choice.text) : it.file.name}</b>{#if state?.kind === 'failed' && src}<small class="line failed" role="alert">{state.why}</small>{:else if choice}<small class="line">{at + 1} of {all.length}</small>{:else}<small class="line">{[it.message.from && (isMe(it.message.from) ? 'You' : it.message.from.name), brief(it.message.at, store.now)].filter(Boolean).join(', ')}</small>{/if}</div>
      <div class="tools">
        {#if reactions.canMake(it.file, it.message)}<button class="tool" aria-label="Make Reaction" title="Make Reaction" onclick={() => { if (it) { reactions.making = it; files.viewing = undefined } }}><Glyph name="smile" /></button>{/if}
        {#if markup.canMarkUp(it.file, it.message)}<button class="tool" aria-label="Mark Up" title="Mark Up (Ctrl Shift M)" onclick={markUp}><Glyph name="markUp" /></button>{/if}
        {#if android}<button class="tool" aria-label="Share" title="Share" onclick={() => files.share(it.file, it.message)}><Glyph name="share" /></button>{/if}
        <button class="tool" aria-label="Copy" title="Copy" onclick={() => files.copy(it.file, it.message)}><Glyph name="copy" /></button>
        <button class="tool" aria-label={saved ? 'Saved to Downloads' : 'Save to Downloads'} title={saved ? 'Saved to Downloads' : 'Save to Downloads'} onclick={() => files.save(it.file, it.message)}><Glyph name={saved ? 'check' : 'save'} /></button>
        <button class="tool" aria-label="Close" title="Close" onclick={close}><Glyph name="close" /></button>
      </div>
    </header>
    {#if choice && (can || about)}
      <div class="choose" bind:clientHeight={foot}>
        {#if about}<p><Words text={about} names={[]} /></p>{/if}
        {#if can}<button class={['act', { first: !chosen }]} aria-pressed={chosen} onclick={choose}>{#if chosen}<Glyph name="check" size={14} />Chosen{:else}{chooses(choice.text)}{/if}</button>{/if}
      </div>
    {/if}
    {#if at > 0}<button class="round step" aria-label="Previous Picture" title="Previous Picture" onclick={() => go(-1)}><Glyph name="back" size={16} /></button>{/if}
    {#if at < all.length - 1}<button class="round step next" aria-label="Next Picture" title="Next Picture" onclick={() => go(1)}><Glyph name="forward" size={16} /></button>{/if}
  {/if}
</div>

<style>
  .viewer { position: fixed; z-index: 25; inset: 0; } .viewer:focus { outline: 0; }
  .back { position: absolute; inset: 0; background: var(--page); }
  .back, header, .step, .choose { opacity: 0; transition: opacity 0.24s ease-out; } .open > .back, .open > header, .open > .step, .open > .choose { opacity: 1; }
  .stage { position: absolute; inset: 0 0 var(--choose, 0); overflow: hidden; display: flex; } .zoomed { overflow: auto; }
  .middle { margin: auto; }
  .picture { display: grid; place-items: center; background: var(--code); will-change: transform; }
  img { width: 100%; height: 100%; } p { padding: 16px; color: var(--secondary); text-align: center; }
  header { position: absolute; inset: 0 0 auto; height: 56px; pointer-events: none; }
  .about { height: 100%; display: grid; align-content: center; justify-items: center; gap: 1px; padding: 0 216px; }
  .narrow .about { justify-items: start; padding: 0 212px 0 16px; }
  .about > * { max-width: 100%; } b { font-weight: 500; } small { font-size: var(--t-detail); color: var(--secondary); } .failed { color: var(--alert); }
  .tools { position: absolute; right: 16px; top: 10px; display: flex; gap: 4px; pointer-events: auto; } .narrow .tools { right: 10px; }
  .tool { width: 36px; height: 36px; display: grid; place-items: center; border-radius: var(--pill); } .tool:hover { background: var(--control); }
  .step { position: absolute; left: 16px; top: calc(50% + 10px); } .next { left: auto; right: 16px; }
  .narrow .step { top: auto; bottom: 14px; }
  .choose { position: absolute; inset: auto 0 0; display: grid; justify-items: center; gap: 10px; padding: 12px 24px 16px; } .narrow .choose { padding: 12px 64px 14px; }
  .choose p { max-width: 560px; max-height: 4.2em; overflow-y: auto; padding: 0; font-size: var(--t-second); line-height: 1.4; } .choose .act { min-width: 200px; max-width: 100%; }
  /* What there is to do is under the thumb, and the next picture is a swipe away. */
  :global(.phone) {
    .stage { touch-action: none; overflow: hidden; bottom: calc(64px + var(--choose, 0px) + var(--foot)); } .step { display: none; } .viewer { user-select: none; -webkit-user-select: none; }
    .choose, .narrow .choose { bottom: calc(64px + var(--foot)); padding: 8px var(--side); justify-items: stretch; } .choose p { justify-self: center; }
    .picture { background: none; } header { height: calc(56px + var(--safe-top)); padding-top: var(--safe-top); } .about { justify-items: start; padding: 0 56px 0 var(--side); }
    .tools { position: fixed; inset: auto 0 var(--foot); justify-content: space-around; padding: 4px 16px; background: color-mix(in srgb, var(--page), transparent 12%); } .tool { width: 56px; height: 56px; }
    .tool:last-child { position: fixed; top: calc(var(--safe-top) + 4px); right: 4px; width: 48px; height: 48px; }
  }
</style>
