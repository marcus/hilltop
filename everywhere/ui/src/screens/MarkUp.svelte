<script lang="ts">
  import { flushSync, tick, untrack, type Snippet } from 'svelte'
  import { parts as inPlace, sharePlace } from '../lib/chats'
  import { closes } from '../lib/back'
  import { files } from '../lib/files.svelte'
  import { Pair } from '../lib/finger'
  import { evenly, tip } from '../lib/guess'
  import { fontOf, readyToWrite } from '../lib/ink'
  import { closeWindow } from '../lib/hilltop'
  import type { Touch } from '../lib/marker'
  import { along, boundsOf, calm, edgeOf, far, gripsAround, gripSize, gripsOf, halo, inkOf, lettering, lineOf, partsOf, pathOf, sameRect, toward, wayOf, wordRoom, wordStep, type Mark, type Part, type Point, type Rect } from '../lib/marks'
  import { markup, tileOf, type Opened } from '../lib/markup.svelte'
  import { grown, still } from '../lib/motion'
  import { phone } from '../lib/phone'
  import { room } from '../lib/room.svelte'
  import { store } from '../lib/store.svelte'
  import MarkUpBar from './MarkUpBar.svelte'
  import Wait from './Wait.svelte'

  // Draws on a picture. It grows out of the message box, or from where it was being looked at, and goes back into the message box.
  let { opened }: { opened: Opened } = $props()
  const o = untrack(() => opened), marker = $derived(o.marker)
  let panel = $state<HTMLElement>(), stage = $state<HTMLElement>(), paper = $state<HTMLElement>(), clip = $state<HTMLElement>(), sheet = $state<HTMLElement>(), over = $state<HTMLElement>(), image = $state<HTMLImageElement>(), copy = $state<HTMLCanvasElement>()
  const width = $derived(room.width), height = $derived(room.height)
  let zoom = $state(1), inks = $state(false)
  /** Grown from its place, and no longer moving, so there can be drawing. */
  let open = $state(false), settled = $state(false), leaving = $state(false)
  /** The marks change many times a second. What shows is read again once for each picture on screen. */
  let beat = $state(0)
  readyToWrite()
  $effect(() => { const m = marker; if (!m) return; m.redraw = () => { beat++ }; m.snapped = snap; return () => { m.redraw = () => {} } })
  const now = $derived.by(() => {
    void beat
    const m = marker
    if (!m) return
    const { current, inHand, markup: { marks: still }, tool, chosen, typing, shown, crop, liveCrop, first, isDrawing, live, isShaping, soFar } = m
    const i = inHand < 0 ? current.length : inHand
    return { marks: current, below: current.slice(0, i), held: current.slice(i, i + 1), above: current.slice(i + 1), still, numbers: current.filter(m => m.kind === 'number').map(m => m.id), tool, chosen, typing, shown, crop, liveCrop, first, busy: isDrawing && !!live && !isShaping, soFar }
  })

  // MARK: Where it is

  const narrow = $derived(width < 480), side = $derived(narrow ? 8 : 24), top = $derived((narrow ? 16 : 52) + room.top), bottom = $derived((narrow ? phone ? 140 : 122 : 80) + room.bottom)
  let shown = $state.raw<Rect>({ x: 0, y: 0, ...o.shape })
  $effect.pre(() => { const s = now?.shown ?? { x: 0, y: 0, ...o.shape }; if (!sameRect(s, untrack(() => shown))) { zoom = 1; shown = s } })
  /** Where it rests. A small one grows a little, so there is something to draw on. */
  const at = $derived.by(() => {
    const room = { w: Math.max(width - 2 * side, 1), h: Math.max(height - top - bottom, 1) }, s = Math.min(room.w / shown.w, room.h / shown.h, Math.max(1, Math.min(2, 240 / Math.max(shown.w, shown.h, 1)))) * zoom
    const w = shown.w * s, h = shown.h * s
    const whole = (v: number) => Math.round(v * devicePixelRatio) / devicePixelRatio // so that nothing has to be blended
    return { k: s, w, h, left: w <= room.w ? whole(side + (room.w - w) / 2) : side, top: h <= room.h ? whole(top + (room.h - h) / 2) : top, x: shown.x, y: shown.y }
  })
  $effect(() => { if (marker) marker.beyond = (gripSize / 2 + 3) / at.k })
  $effect(() => { void width; void height; zoom = 1 })
  // The kept part grows into place, or the rest comes back around it.
  let was: { size: string; at: typeof at } | undefined
  $effect(() => {
    const to = at, size = `${width} ${height}`, from = was
    was = { size, at: to }
    if (!from || from.size !== size || from.at.x === to.x && from.at.y === to.y && Math.abs(from.at.w / from.at.k - to.w / to.k) < 0.5 && Math.abs(from.at.h / from.at.k - to.h / to.k) < 0.5 || still() || !clip || !sheet) return
    const f = from.at, about = { duration: 240, easing: 'ease-in-out' }, put = (a: typeof at, k: number) => `translate(${-a.x * a.k}px, ${-a.y * a.k}px) scale(${k})`
    paper!.animate([{ left: f.left + 'px', top: f.top + 'px', width: f.w + 'px', height: f.h + 'px' }, { left: to.left + 'px', top: to.top + 'px', width: to.w + 'px', height: to.h + 'px' }], about)
    sheet.animate([{ transform: put(f, f.k / to.k) }, { transform: put(to, 1) }], about)
    over?.animate([{ opacity: 0 }, { opacity: 0, offset: 0.8 }, { opacity: 1 }], about)
  })

  /** The size of the copy, once there is one. */
  let copied = $state('')
  // Where WebKit paints without the graphics card, all that is under a mark is painted again as it moves. A copy at the size
  // it has on screen only has to be put back, and a large photo would have to be made smaller every time.
  $effect(() => {
    const c = copy, img = image, { size } = marker ?? {}, dense = devicePixelRatio * at.k
    if (!c || !img || !size) return
    let stop = false
    const paint = async () => {
      try { await img.decode() } catch { return }
      const w = Math.min(Math.round(size.w * dense), img.naturalWidth), h = Math.min(Math.round(size.h * dense), img.naturalHeight)
      if (stop || copied === `${w} ${h}`) return
      c.width = w; c.height = h
      const brush = c.getContext('2d')!
      brush.imageSmoothingQuality = 'high'; brush.drawImage(img, 0, 0, w, h)
      copied = `${w} ${h}`
    }
    const t = setTimeout(() => void paint(), untrack(() => copied) ? 150 : 0)
    return () => { stop = true; clearTimeout(t) }
  })

  function closer(to: number, e?: { clientX: number; clientY: number }) {
    if (!stage || !paper) return
    const r = paper.getBoundingClientRect(), cx = e?.clientX ?? width / 2, cy = e?.clientY ?? (top + height - bottom) / 2, px = Math.min(Math.max((cx - r.left) / r.width, 0), 1), py = Math.min(Math.max((cy - r.top) / r.height, 0), 1)
    flushSync(() => { zoom = Math.min(Math.max(to, 1), 8) })
    // The point under the pointer stays there.
    const n = paper.getBoundingClientRect()
    stage.scrollLeft += n.left + px * n.width - cx; stage.scrollTop += n.top + py * n.height - cy
  }
  /** Tells what can be seen, for a mark that goes in the middle of it. */
  function look() {
    if (!marker || !paper) return
    const r = paper.getBoundingClientRect(), k = at.k, l = Math.max(-r.left, 0), t = Math.max(-r.top, 0)
    marker.visible = { x: shown.x + l / k, y: shown.y + t / k, w: (Math.min(r.right, width) - Math.max(r.left, 0)) / k, h: (Math.min(r.bottom, height) - Math.max(r.top, 0)) / k }
  }

  // MARK: In and out

  const tile = () => { const f = o.file; return f && files.in(o.place).some(w => w.id === f.id) ? tileOf(f.id) : undefined }
  function move(back: boolean): Promise<unknown> | undefined {
    const home = tile()
    home?.scrollIntoView({ block: 'nearest', inline: 'nearest' })
    const from = home?.getBoundingClientRect() ?? o.from
    if (still() || !paper || !from) return
    const [small, whole] = grown(paper, from, new DOMRect(0, 0, width, height), home ? 12 * store.look.round : 0)
    return paper.animate(back ? [whole, small] : [small, whole], { duration: 280, easing: 'cubic-bezier(0.2, 0.8, 0.2, 1)', fill: back ? 'forwards' : 'none' }).finished.catch(() => {})
  }
  $effect(() => {
    const before = document.activeElement as HTMLElement | null
    panel!.focus({ preventScroll: true })
    untrack(() => { const going = move(false); open = true; if (going) void going.then(() => { settled = true }); else settled = true })
    return () => { if (before?.isConnected && panel?.contains(document.activeElement)) before.focus({ preventScroll: true }) }
  })
  // Its chat was left or deleted, or somebody signed out.
  $effect(() => { if (o.place !== sharePlace && store.selection !== inPlace(o.place)[0]) untrack(() => void markup.leave()) })

  async function close() {
    if (!open || leaving) return
    leaving = true; flush(); inks = false
    // What couldn't be kept stays here, where it can be seen and tried again.
    if (!await markup.settle(image)) { leaving = false; return }
    // What was drawn on a sent picture goes into a reply, so that is where you end up.
    const thread = inPlace(o.place)[1]
    if (o.sent && o.isMarked && thread) {
      files.viewing = undefined; store.openThread(thread)
      // Its place in the thread isn't there until the thread is.
      for (let i = 0; i < 20 && !tile(); i++) await new Promise(requestAnimationFrame)
    }
    await tick()
    open = false
    await move(true)
    await markup.close(o)
  }

  // Marks are kept as they are made, and words while they are being written.
  $effect(() => { void now?.soFar; if (marker) untrack(() => { if (!marker.typing) void markup.marked(o) }) })
  $effect(() => { if (!now?.typing) return; const t = setInterval(() => void markup.marked(o), 500); return () => clearInterval(t) })

  // MARK: The hand

  let waiting: Touch[] = [], frame = 0, held: number | undefined, box = new DOMRect()
  const spot = (e: PointerEvent): Touch => ({ at: [shown.x + (e.clientX - box.left) / at.k, shown.y + (e.clientY - box.top) / at.k], pressure: e.pointerType === 'pen' ? e.pressure : undefined, straight: e.shiftKey })
  function flush() { cancelAnimationFrame(frame); frame = 0; if (waiting.length) { const all = waiting; waiting = []; marker?.drag(all) } }
  function press(e: PointerEvent) {
    if (!marker || !settled || leaving || e.button) return
    // Two fingers move the picture and make it larger. What the first one had begun isn't a mark.
    pair.down(e)
    if (pair.two) { flush(); marker.interrupt(); held = undefined; return }
    if (held !== undefined) { flush(); marker.interrupt(); return }
    e.preventDefault()
    box = paper!.getBoundingClientRect(); held = e.pointerId
    stage!.setPointerCapture(e.pointerId)
    marker.press(spot(e), (e.pointerType === 'touch' ? 20 : 9) / at.k)
    beat++
    if (!marker.typing) panel!.focus({ preventScroll: true })
  }
  const pair = new Pair()
  if (phone) $effect(() => closes(() => { if (marker?.typing) marker.finishTyping(); else void close() }))
  function drag(e: PointerEvent) {
    const two = pair.move(e)
    if (two) { closer(zoom * two.by, two); stage!.scrollLeft -= two.x; stage!.scrollTop -= two.y; return }
    if (e.pointerId !== held) return
    // Every step of a fast stroke, drawn once for each picture on screen.
    const all = e.getCoalescedEvents?.() ?? []
    waiting.push(...(all.length ? all : [e]).map(spot))
    frame ||= requestAnimationFrame(flush)
  }
  function lift(e: PointerEvent) { pair.up(e); if (e.pointerId === held) { flush(); held = undefined; marker?.lift() } }
  function lose(e: PointerEvent) { pair.up(e); if (e.pointerId === held) { flush(); held = undefined; marker?.interrupt() } }

  function key(e: KeyboardEvent) {
    const k = e.key, m = marker, plain = !e.ctrlKey && !e.altKey && !e.metaKey, step = e.shiftKey ? 10 : 1
    e.stopPropagation()
    if (e.ctrlKey && k.toLowerCase() === 'q') { e.preventDefault(); void store.quit(); return }
    if (e.ctrlKey && k.toLowerCase() === 'w') { e.preventDefault(); void closeWindow(); return }
    // Every other key belongs to the words. Esc finishes them, and Enter is a new line, as in any label.
    if (m?.typing) { if (k === 'Escape' && !e.isComposing) { e.preventDefault(); m.finishTyping() } return }
    e.preventDefault()
    if (!open || leaving) return
    if (plain && k === 'Enter') { if (!e.repeat) void close(); return }
    if (!m) { if (k === 'Escape') void close(); return }
    if (e.ctrlKey && !e.altKey) {
      if (k.toLowerCase() === 'z') { if (e.shiftKey) m.redo(); else m.undo() } else if (k === 'y') m.redo(); else if (k === 'c') void markup.copy(o)
      return
    }
    if (!plain) return
    look()
    const by: Point | undefined = ({ ArrowLeft: [-step, 0], ArrowRight: [step, 0], ArrowUp: [0, -step], ArrowDown: [0, step] } as Record<string, Point>)[k]
    if (by) { if (m.tool === 'crop' || m.chosen) m.nudge(...by); else stage!.scrollBy(by[0] * 40, by[1] * 40) }
    else if (k === 'Tab') { m.chooseNext(e.shiftKey ? -1 : 1); void tick().then(() => over?.querySelector<HTMLElement>('[aria-pressed=true]')?.focus({ preventScroll: true })) }
    else if (k === 'Delete' || k === 'Backspace') m.delete()
    else if (k === 'Escape') { if (!m.escape()) void close() }
    else if (k === '+' || k === '=') closer(zoom * 1.5)
    else if (k === '-') closer(zoom / 1.5)
    else if (k === '0') closer(1)
    else m.key(k)
  }

  // MARK: Words

  const words = $derived(now?.typing ? now.marks.find(m => m.id === now.typing) : undefined)
  const writes = (el: HTMLTextAreaElement) => {
    el.value = untrack(() => words?.text ?? ''); el.focus({ preventScroll: true })
    return () => panel?.focus({ preventScroll: true })
  }
  // Going to another window isn't the end of them.
  function stop() { if (document.hasFocus()) marker?.finishTyping() }

  // MARK: A rough shape becoming clean

  let morph = $state.raw<{ clean: Mark; d: string }>()
  /** The line itself moves into place, so it is clear what became what. */
  function snap(drawn: Mark, clean: Mark) {
    const n = 96, from = evenly(calm(drawn.points), n)
    let to = evenly(wayOf(clean), n)
    if (still() || from.length !== n || to.length !== n) return
    if (clean.kind === 'box' || clean.kind === 'oval') {
      // Starts where the hand did, and goes the same way around.
      const ring = to.slice(0, -1), apart = (way: Point[]) => way.reduce((n, p, i) => n + far(p, from[i]!), 0)
      to = [ring, ring.toReversed()].map(way => { const start = way.reduce((best, p, i) => far(p, from[0]!) < far(way[best]!, from[0]!) ? i : best, 0); return [...way.slice(start), ...way.slice(0, start + 1)] }).reduce((a, b) => apart(b) < apart(a) ? b : a)
    } else if (clean.kind === 'arrow') {
      // The head was drawn in the same go. It folds into the tip as the clean one appears.
      const end = Math.max(tip(from), 1)
      to = from.map((_, i) => along(clean, Math.min(i / end, 1)))
    }
    const began = performance.now(), go = () => {
      const t = Math.min((performance.now() - began) / 240, 1)
      if (t === 1 || marker?.mark(clean.id) !== clean) { morph = undefined; return }
      const eased = 1 - (1 - t) ** 3
      morph = { clean, d: pathOf(from.map((p, i) => toward(p, to[i]!, eased))) }
      requestAnimationFrame(go)
    }
    go()
  }

  const grips = $derived(!now || now.typing || now.busy ? [] : now.tool === 'crop' ? gripsAround(now.crop, true) : (m => m ? gripsOf(m, (gripSize / 2 + 3) / at.k) : [])(now.marks.find(m => m.id === now.chosen)))
  const left = (x: number) => (x - shown.x) * at.k + 'px', down = (y: number) => (y - shown.y) * at.k + 'px'
  const outline = ({ x, y, w, h }: Rect) => `M${x} ${y}h${w}v${h}h${-w}Z`
</script>

{#snippet drawn(marks: Mark[])}
  {#each marks as m (m.id)}
    {const label = $derived(now!.first + now!.numbers.indexOf(m.id)), bare = $derived(now!.typing === m.id)}
    <g>
      {#if morph?.clean !== m}
        {#if now!.chosen === m.id && now!.tool !== 'crop' && !leaving}{#each halo(m, 'var(--accent)', 2 / at.k) as p (p.key)}{@render part(p)}{/each}{/if}
        {#each partsOf(m, label, !bare) as p (p.key)}{@render part(p)}{/each}
      {/if}
    </g>
  {/each}
{/snippet}
{#snippet part(p: Part)}
  {#if p.words}<text transform="translate({p.words.at[0]} {p.words.at[1]}) scale({p.words.size / 100})" style:font={fontOf(100, p.words.round)} fill={p.color}>{p.words.text}</text>
  {:else}<path d={p.d} fill={p.filled ? p.color : 'none'} stroke={p.line ? p.color : 'none'} stroke-width={p.line} />{/if}
{/snippet}

<svelte:window onkeydowncapture={key} />
<!-- svelte-ignore a11y_no_noninteractive_element_interactions, a11y_no_static_element_interactions -->
<div class={['up', { open }]} role="dialog" aria-modal="true" aria-label="Mark Up" tabindex="-1" bind:this={panel} oncontextmenu={e => e.preventDefault()}>
  <div class="back"></div>
  <div class="stage" bind:this={stage} onpointerdown={press} onpointermove={drag} onpointerup={lift} onpointercancel={lose} onlostpointercapture={lose} onwheel={e => { if (e.ctrlKey && settled) { e.preventDefault(); closer(zoom * Math.exp(-e.deltaY / 300), e) } }}>
    <div class="room" style:width="{Math.max(width, at.w + 2 * side)}px" style:height="{Math.max(height, at.h + top + bottom)}px">
      <div class={['paper', { gone: !open && !o.from && !tile() }]} style:left="{at.left}px" style:top="{at.top}px" style:width="{at.w}px" style:height="{at.h}px" style:cursor={now?.tool === 'text' ? 'text' : 'crosshair'} bind:this={paper}>
        {#if marker && now && o.picture}
          <div class="clip" bind:this={clip}>
            <div class="sheet" style:width="{marker.size.w * at.k}px" style:height="{marker.size.h * at.k}px" style:transform="translate({-shown.x * at.k}px, {-shown.y * at.k}px)" bind:this={sheet}>
              <img src={o.picture} alt="" decoding="sync" draggable="false" class={{ copied }} bind:this={image} /><canvas bind:this={copy}></canvas>
              <!-- The mark in hand is painted on its own, so the others don't have to be painted again with every step it takes. -->
              {#snippet layer(inside: Snippet)}<svg viewBox="0 0 {marker!.size.w} {marker!.size.h}" preserveAspectRatio="none" aria-hidden="true">{@render inside()}</svg>{/snippet}
              {#snippet below()}{@render drawn(now!.below)}{/snippet}
              {#snippet held()}
                {@render drawn(now!.held)}
                {#if morph}{const m = $derived(morph.clean), line = $derived(lineOf(m.width) * m.unit)}
                  <path d={morph.d} fill="none" stroke={edgeOf(m.color)} stroke-width={line + 2.4 * m.unit} /><path d={morph.d} fill="none" stroke={inkOf[m.color]} stroke-width={line} />{/if}
              {/snippet}
              {#snippet above()}
                {@render drawn(now!.above)}
                {#if now!.tool === 'crop'}
                  {const r = $derived(now!.crop)}
                  <path class="shade" d="M0 0H{marker!.size.w}V{marker!.size.h}H0Z{outline(r)}" />
                  {#if now!.liveCrop}<path class="thin" d="M{r.x + r.w / 3} {r.y}v{r.h}M{r.x + r.w * 2 / 3} {r.y}v{r.h}M{r.x} {r.y + r.h / 3}h{r.w}M{r.x} {r.y + r.h * 2 / 3}h{r.w}" />{/if}
                  <path class="thin whole" d={outline(r)} />
                {/if}
              {/snippet}
              {@render layer(below)}{@render layer(held)}{#if now.above.length || now.tool === 'crop'}{@render layer(above)}{/if}
            </div>
          </div>
          <div class="over" bind:this={over}>
            <!-- What a screen reader finds. Pressing goes to the picture itself. They wait for a hand to finish. -->
            {#each now.still as m (m.id)}{const b = $derived(boundsOf(m))}
              <button class="mark" tabindex="-1" aria-label={marker.nameOf(m)} aria-pressed={now.chosen === m.id} style:left={left(b.x)} style:top={down(b.y)} style:width="{b.w * at.k}px" style:height="{b.h * at.k}px" onclick={() => { if (now.chosen === m.id) marker.editText(m.id); else marker.choose(m.id) }}></button>
            {/each}
            {#if settled && open}{#each grips as g (g.kind + g.i)}<i class={['grip', g.kind, { flat: g.kind === 'side' && g.i % 2 === 0 }]} style:left={left(g.at[0])} style:top={down(g.at[1])}></i>{/each}{/if}
            {#if words}{const l = $derived(lettering(words)), k = $derived(l.size * at.k / 100)}
              <div class="writing" style:left={left(l.inner.x)} style:top={down(l.inner.y)} style:width="{(l.inner.w + l.size * 0.4) * at.k}px" style:height="{l.inner.h * at.k}px">
                <textarea aria-label="Text on the Picture" spellcheck="false" style:font={fontOf(100, false)} style:line-height="{wordStep * 100}px" style:width="{wordRoom * 100}px" style:height="{l.lines.length * wordStep * 100 + 60}px" style:color={edgeOf(words.color)} style:transform="scale({k})" oninput={e => marker.type(e.currentTarget.value)} onpointerdown={e => e.stopPropagation()} onblur={stop} {@attach writes}></textarea>
              </div>
            {/if}
          </div>
        {:else if o.still}<img class="stand" src={o.still} alt="" decoding="sync" />{:else}<Wait />{/if}
      </div>
    </div>
  </div>
  {#if o.problem}<div class="middle"><p class="note" role="alert">{o.problem}</p></div>{/if}
  <div class="foot">
    {#if o.unkept}<p class="note" role="alert">{o.unkept}</p>{/if}
    {#if marker}<MarkUpBar {marker} {beat} {narrow} bind:inks done={close} />{:else if o.problem}<button class="act first" onclick={close}>Done</button>{/if}
  </div>
</div>

<style>
  .up { position: fixed; z-index: 26; inset: 0; overflow: hidden; } .up:focus { outline: 0; }
  .back { position: absolute; inset: 0; background: var(--sidebar); opacity: 0; transition: opacity 0.28s ease-out; } .open .back { opacity: 1; }
  .stage { position: absolute; inset: 0; overflow: auto; scrollbar-width: none; touch-action: none; }
  .room { position: relative; overflow: hidden; }
  .paper { position: absolute; background: var(--code); transition: opacity var(--quick); } .gone { opacity: 0; }
  .clip { position: absolute; inset: 0; overflow: hidden; }
  .sheet { position: absolute; left: 0; top: 0; transform-origin: 0 0; }
  .sheet img, canvas, svg { position: absolute; inset: 0; width: 100%; height: 100%; } .copied { visibility: hidden; }
  /* The picture stays as it is while the marks above it change. */
  canvas, svg { will-change: transform; }
  .stand { width: 100%; height: 100%; object-fit: cover; }
  svg { overflow: hidden; stroke-linecap: round; stroke-linejoin: round; } /* Drawn from the letters it was measured with, whatever the zoom. */
  text { white-space: pre; text-rendering: geometricPrecision; }
  .shade { fill: rgb(0 0 0 / 0.55); fill-rule: evenodd; } .thin { fill: none; stroke: rgb(255 255 255 / 0.5); stroke-width: 0.75; vector-effect: non-scaling-stroke; } .whole { stroke: #fff; stroke-width: 1.5; }
  .over { position: absolute; inset: 0; pointer-events: none; }
  .mark { position: absolute; outline: 0; }
  .grip { position: absolute; width: 10px; height: 10px; margin: -5px 0 0 -5px; border-radius: 50%; background: #fff; border: 1.5px solid var(--accent); box-shadow: 0 0.5px 3px rgb(0 0 0 / 0.35); }
  .bend { width: 8px; height: 8px; margin: -4px 0 0 -4px; background: var(--accent); border-color: #fff; }
  .side { width: 5px; height: 20px; margin: -10px 0 0 -2.5px; border-radius: 3px; } .flat { width: 20px; height: 5px; margin: -2.5px 0 0 -10px; }
  .writing { position: absolute; overflow: hidden; pointer-events: auto; }
  textarea { text-rendering: geometricPrecision; display: block; resize: none; overflow: hidden; white-space: pre-wrap; overflow-wrap: anywhere; transform-origin: 0 0; user-select: text; -webkit-user-select: text; }
  .foot { position: absolute; inset: auto 12px 16px; display: grid; justify-items: center; gap: 16px; pointer-events: none; opacity: 0; transform: translateY(7px); transition: opacity 0.16s ease-out, transform 0.16s ease-out; }
  .open .foot { opacity: 1; transform: none; transition: opacity 0.24s 0.12s ease-out, transform 0.24s 0.12s ease-out; } .foot > .act { pointer-events: auto; }
  .middle { position: absolute; inset: 0; display: grid; place-items: center; pointer-events: none; }
  .note { max-width: 520px; padding: 10px 16px; border-radius: calc(20px * var(--round)); background: var(--field); text-align: center; }
  :global(.phone) .foot { bottom: calc(12px + var(--foot)); grid-template-columns: minmax(0, 1fr); } :global(.phone) .up { user-select: none; -webkit-user-select: none; }
</style>
