<script lang="ts">
  import { onDestroy } from 'svelte'
  import { closest, moved, sideOf, squareOf, whole, zoomed, type Crop } from '../lib/crop'
  import { newID, ready } from '../lib/files.svelte'
  import { Pair } from '../lib/finger'
  import * as hilltop from '../lib/hilltop'
  import { reactions, type Making } from '../lib/reactions.svelte'
  import { store } from '../lib/store.svelte'
  import type { WaitingFile } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import Panel from './Panel.svelte'
  import Wait from './Wait.svelte'

  /** Move and zoom a picture in the shape others will see it in: a circle for a person, and a `square` like its letters for a group. */
  type Source = { path: string; use: (path: string) => Promise<unknown>; making?: never } | { making: Making; path?: never; use?: never }
  let { path, making, square = false, use, close }: Source & { square?: boolean; close: () => void } = $props()
  const id = newID(), pair = new Pair()
  let file: WaitingFile | undefined, gone = false
  let url = $state(''), crop = $state.raw<Crop>(whole(1, 1)), problem = $state(''), busy = $state(false), wide = $state(0)
  let name = $state('')
  const chat = $derived(store.chats.find(c => c.id === making?.message.chat))
  const taken = $derived(chat?.art?.some(a => a.name.toLowerCase() === name.trim().toLowerCase()))
  const disabled = $derived(!url || busy || !!making && (!name.trim() || taken))
  const shown = $derived(Math.max(wide - 32, 1)), scale = $derived(shown / sideOf(crop))
  const clip = $derived.by(() => {
    const x = crop.x * scale, y = crop.y * scale, r = shown / 2
    return square ? `inset(${y - r}px ${crop.w * scale - x - r}px ${crop.h * scale - y - r}px ${x - r}px round calc(${shown * 0.28}px * var(--round)))` : `circle(${r}px at ${x}px ${y}px)`
  })

  async function load() {
    try {
      file = making ? await hilltop.takeSent(id, making.message.chat, making.message.id, making.file.id) : await hilltop.takeIn(id, path!)
      if (!file.width) throw new hilltop.Problem('no_picture', 'Hilltop can’t use this picture. Try another one.')
      const seen = await hilltop.markUp(file)
      await ready(seen.url)
      if (gone) { done(); return }
      crop = whole(seen.width, seen.height); url = seen.url
    } catch (e) { problem = hilltop.problemOf(e).message }
  }
  function done() { void hilltop.closeMarkUp(id); void hilltop.letGo([id]) }
  void load()
  onDestroy(() => { gone = true; done() })

  async function finish() {
    if (disabled) return
    busy = true
    try {
      const { x, y, side } = squareOf(crop)
      const cut = await hilltop.cutPicture(id, x, y, side)
      if (making) await reactions.add(making, name.trim(), cut)
      else await use!(cut)
      close()
    } catch (e) { problem = hilltop.problemOf(e).message }
    busy = false
  }

  let from: { x: number; y: number } | undefined
  function press(e: PointerEvent & { currentTarget: HTMLElement }) {
    if (e.button) return
    e.currentTarget.focus({ preventScroll: true }); e.currentTarget.setPointerCapture(e.pointerId)
    pair.down(e); from = { x: e.clientX, y: e.clientY }
  }
  function drag(e: PointerEvent) {
    const two = pair.move(e)
    if (two) crop = moved(zoomed(crop, crop.zoom * two.by), two.x / shown, two.y / shown)
    else if (from && !pair.two) crop = moved(crop, (e.clientX - from.x) / shown, (e.clientY - from.y) / shown)
    if (from) from = { x: e.clientX, y: e.clientY }
  }
  // The finger that stays goes on from where it is.
  function lift(e: PointerEvent) { pair.up(e); from = undefined }
  function key(e: KeyboardEvent) {
    const by = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[e.key]
    if (!by) return
    e.preventDefault(); crop = moved(crop, by[0]! * 0.05, by[1]! * 0.05)
  }
  /** A finger on the picture moves it, and not the sheet it is on. */
  const own = (el: HTMLElement) => {
    const stop = (e: Event) => e.stopPropagation()
    for (const kind of ['touchstart', 'touchmove']) el.addEventListener(kind, stop, { passive: true })
    el.focus({ preventScroll: true })
  }
</script>

<Panel title={making ? 'Make Reaction' : 'Move and Zoom'} onclose={close} compact onkey={e => { if (e.key === 'Enter' && !(e.target as Element).closest('button')) { e.preventDefault(); void finish() } }}>
  <!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions -->
  <div class="stage" role="application" aria-label="Picture" tabindex="0" bind:clientWidth={wide} {@attach own} onpointerdown={press} onpointermove={drag} onpointerup={lift} onpointercancel={lift} onkeydown={key}
    onwheel={e => { e.preventDefault(); crop = zoomed(crop, crop.zoom * Math.exp(-e.deltaY / 300)) }}>
    {#if url}
      <!-- What stays outside is still there to move in. -->
      <div class="all" style:width="{crop.w * scale}px" style:height="{crop.h * scale}px" style:transform="translate({wide / 2 - crop.x * scale}px, {wide / 2 - crop.y * scale}px)">
        <img src={url} alt="" draggable="false" /><i></i>
        <img src={url} alt="" draggable="false" style:clip-path={clip} />
      </div>
      <b class="ring" style:border-radius={square ? `calc(${shown * 0.28}px * var(--round))` : '50%'}></b>
    {:else if problem}<p role="alert">{problem}</p>
    {:else}<Wait />{/if}
  </div>
  <label class="zoom"><Glyph name="minus" size={16} /><input type="range" aria-label="Zoom" min="1" max={closest} step="0.01" value={crop.zoom} disabled={!url} oninput={e => (crop = zoomed(crop, +e.currentTarget.value))} /><Glyph name="plus" size={16} /></label>
  {#if making}
    <div class="entry naming"><label for="reaction-name">For everyone in {chat?.group_title || chat?.title}</label>
      <input id="reaction-name" disabled={!url || busy} aria-label="Reaction name" placeholder="Reaction name" bind:value={name} oninput={() => (problem = '')} autocapitalize="off" autocomplete="off" spellcheck="false" />
    </div>
  {/if}
  {#if url && (problem || taken)}<small role="alert">{taken ? 'That name is already in use.' : problem}</small>{/if}
  <div class="acts"><button class="act" onclick={close}>Cancel</button><button class="act first" {disabled} onclick={finish}>{making ? 'Add and React' : 'Use Picture'}</button></div>
</Panel>

<style>
  .stage { position: relative; width: 100%; max-width: min(100%, 52vh); aspect-ratio: 1; margin: 0 auto; flex: none; display: grid; place-items: center; overflow: hidden; border-radius: var(--row); background: var(--code); touch-action: none; cursor: grab; outline: 0; }
  .stage:active { cursor: grabbing; }
  .all { position: absolute; left: 0; top: 0; } .all > * { position: absolute; inset: 0; width: 100%; height: 100%; max-width: none; }
  img { background: #fff; } i { background: rgb(0 0 0 / 0.6); }
  .ring { position: absolute; inset: 15px; box-shadow: inset 0 0 0 1px #fff; pointer-events: none; }
  .stage:focus-visible .ring { box-shadow: inset 0 0 0 3px #fff; }
  p { padding: 24px; text-align: center; color: var(--secondary); }
  .zoom { display: flex; align-items: center; gap: 12px; color: var(--secondary); padding: 0 16px; }
  /* A bare line and a knob, the same in every browser that Hilltop draws in. */
  .naming { flex-direction: column; align-items: stretch; gap: 4px; flex: none; }
  .naming label { width: 100%; font-size: var(--t-second); overflow-wrap: anywhere; }
  .naming input { flex: none; width: 100%; }
  small { color: var(--alert); }
  .zoom input { flex: 1; min-width: 0; height: 28px; margin: 0; appearance: none; background: none; border-radius: var(--pill); cursor: pointer; }
  .zoom input::-webkit-slider-runnable-track { height: 4px; border-radius: 2px; background: var(--outline); }
  .zoom input::-webkit-slider-thumb { appearance: none; width: 20px; height: 20px; margin-top: -8px; border-radius: 50%; background: var(--button); }
  .zoom input:disabled { opacity: 0.5; }
  :global(.phone) .zoom input { height: 48px; } :global(.phone) .zoom input::-webkit-slider-thumb { width: 28px; height: 28px; margin-top: -12px; }
</style>
