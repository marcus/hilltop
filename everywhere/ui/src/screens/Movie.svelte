<script lang="ts">
  import { onMount } from 'svelte'
  import { closes } from '../lib/back'
  import { isActive, placeOf, threadOf } from '../lib/chats'
  import { frameTime } from '../lib/files'
  import { files } from '../lib/files.svelte'
  import * as hilltop from '../lib/hilltop'
  import { previews } from '../lib/previews.svelte'
  import { store } from '../lib/store.svelte'
  import type { Attachment, Message } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import Wait from './Wait.svelte'

  /** Either the clip itself, or a still that points back to it. */
  let { file, message }: { file: Attachment; message: Message } = $props()
  const source = $derived({ message: file.frame?.message ?? message.id, file: file.frame?.file ?? file.id })
  const canReply = $derived(store.selected && isActive(store.selected) && message.pos !== undefined)
  let panel: HTMLDialogElement, video = $state<HTMLVideoElement>()!
  let url = $state(''), problem = $state(''), unavailable = $state(false)
  let playing = $state(false), loaded = $state(false), seeking = $state(false)
  let duration = $state(0), position = $state(0), ms = $state(0), aspect = $state(1)
  let point = $state<{ x: number; y: number }>()
  function close() { if (files.movie?.file === file) files.movie = undefined }
  $effect(() => { if (store.selection !== message.chat || store.joining) close() })

  onMount(() => {
    previews.playing = undefined
    const dialog = panel
    dialog.showModal()
    const off = closes(close)
    let gone = false
    void hilltop.movie(message.chat, source.message, source.file).then(clip => {
      if (gone) void hilltop.closeMovie(clip.url)
      else url = clip.url
    }).catch(e => {
      const { code, message } = hilltop.problemOf(e)
      unavailable = ['no_file', 'no_files', 'no_message', 'file_gone'].includes(code)
      problem = unavailable ? 'This video is no longer available.' : message
    })
    return () => {
      gone = true
      off()
      dialog.close()
      if (url) void hilltop.closeMovie(url)
    }
  })
  function failed() { problem = 'Hilltop can’t play this video.' }
  async function outside(save: boolean) {
    try {
      await (save ? hilltop.saveFile : hilltop.openFile)(message.chat, source.message, source.file)
      close()
    } catch (e) { problem = hilltop.problemOf(e).message }
  }

  // The playhead can be between frames. Record the time of the picture actually presented.
  function watch(el: HTMLVideoElement) {
    if (!el.requestVideoFrameCallback) {
      el.ontimeupdate = () => (position = ms = Math.round(el.currentTime * 1000))
      return () => el.pause()
    }
    // Chromium can present the picture before seeked. WebKit can reuse a
    // picture for several seeks, so keep the slider position independent.
    const next: VideoFrameRequestCallback = (_, frame) => {
      ms = Math.max(0, Math.round(frame.mediaTime * 1000))
      if (!el.paused) position = ms
      id = el.requestVideoFrameCallback(next)
    }
    let id = el.requestVideoFrameCallback(next)
    return () => { el.cancelVideoFrameCallback(id); el.pause() }
  }
  function start() {
    if (!video.videoWidth || !video.videoHeight || !Number.isFinite(video.duration)) return failed()
    aspect = video.videoWidth / video.videoHeight
    duration = Math.ceil(video.duration * 1000)
    if (file.frame) {
      ms = file.frame.ms
      seek(file.frame.ms)
      point = { x: file.frame.x, y: file.frame.y }
    }
  }
  function seek(to: number) {
    video.pause()
    point = undefined
    position = to
    if (!video.requestVideoFrameCallback) ms = to
    // A frame at 3.333333s rounds to 3333ms. Seek just inside it.
    video.currentTime = Math.min((to + 1) / 1000, video.duration)
    seeking = video.seeking
  }
  function play() {
    if (!video.paused) return video.pause()
    point = undefined
    if (video.ended) video.currentTime = 0
    void video.play().catch(e => { if (e.name !== 'AbortError') failed() })
  }
  function mark(x: number, y: number) {
    if (!loaded || video.seeking) return
    video.pause()
    const unit = (n: number) => Math.min(1, Math.max(0, n))
    point = { x: unit(x), y: unit(y) }
  }
  function pause(e: PointerEvent) { if (!e.button) video.pause() }
  function press(e: MouseEvent) {
    if (!e.detail) return mark(point?.x ?? 0.5, point?.y ?? 0.5)
    const r = video.getBoundingClientRect()
    mark((e.clientX - r.left) / r.width, (e.clientY - r.top) / r.height)
  }
  function move(e: KeyboardEvent) {
    if (!e.key.startsWith('Arrow')) return
    e.preventDefault()
    const step = e.shiftKey ? 10 : 1
    const dx = e.key === 'ArrowLeft' ? -step : e.key === 'ArrowRight' ? step : 0
    const dy = e.key === 'ArrowUp' ? -step : e.key === 'ArrowDown' ? step : 0
    mark((point?.x ?? 0.5) + dx / video.videoWidth, (point?.y ?? 0.5) + dy / video.videoHeight)
  }
  function reply() {
    if (!point || !canReply || !video.paused || video.seeking || store.selection !== message.chat) return
    const canvas = document.createElement('canvas'), c = canvas.getContext('2d')!
    const scale = Math.min(1, 1200 / Math.max(video.videoWidth, video.videoHeight))
    canvas.width = Math.max(1, Math.round(video.videoWidth * scale))
    canvas.height = Math.max(1, Math.round(video.videoHeight * scale))
    c.drawImage(video, 0, 0, canvas.width, canvas.height)
    const r = Math.min(canvas.width, canvas.height) / 24
    c.beginPath()
    c.arc(point.x * canvas.width, point.y * canvas.height, r, 0, Math.PI * 2)
    c.strokeStyle = '#fff'; c.lineWidth = r * 0.48; c.stroke()
    c.strokeStyle = '#175fc4'; c.lineWidth = r * 0.25; c.stroke()
    const frame = { ...source, ms, ...point }
    store.replyTo(message)
    files.attach(placeOf(message.chat, threadOf(message)), [{ frame, canvas }])
    close()
  }
</script>

<dialog aria-label="Video" bind:this={panel} oncancel={close}>
  <header><b class="line">{file.frame ? 'Video' : file.name}</b><button class="round" aria-label="Close" title="Close" onclick={close}><Glyph name="close" /></button></header>
  {#if problem}
    <div class="error">
      <p role="alert">{problem}</p>
      {#if url}
        <button class="act" onclick={() => outside(false)}>Open in Another App</button>
        <button class="act" onclick={() => outside(true)}>Save to Downloads</button>
      {:else if !unavailable}
        <button class="act" onclick={() => (files.movie = { file, message })}>Try Again</button>
      {/if}
    </div>
  {:else}
    <div class="stage">
      {#if url}
        <button class={['image', { loaded }]} style:--aspect={aspect} onpointerdown={pause} onclick={press} onkeydown={move} disabled={!loaded}
          aria-label="Mark a spot" aria-describedby="mark-how">
          <span id="mark-how" class="unseen">Press to pause. Use arrow keys to move the mark.</span>
          <!-- svelte-ignore a11y_media_has_caption -->
          <video bind:this={video} {@attach watch} src={url} playsinline preload="auto"
            onloadedmetadata={start} onloadeddata={() => (loaded = true)} onerror={failed}
            onplay={() => (playing = true)} onpause={() => (playing = false)}
            onseeked={() => (seeking = false)}></video>
          {#if point && !seeking}<span class="ring" style:left="{point.x * 100}%" style:top="{point.y * 100}%"></span>{/if}
        </button>
      {/if}
      {#if !loaded}<div class="loading"><Wait /></div>{/if}
    </div>
    <footer>
      <div class="timeline">
        <button class="round" aria-label={playing ? 'Pause' : 'Play'} title={playing ? 'Pause' : 'Play'} disabled={!loaded} onclick={play}><Glyph name={playing ? 'pause' : 'play'} size={22} /></button>
        <input type="range" aria-label="Scrub video" aria-valuetext={frameTime(ms)} min="0" max={duration} step="1" value={position} disabled={!loaded} oninput={e => seek(e.currentTarget.valueAsNumber)} />
        <time>{frameTime(ms)}</time>
      </div>
      {#if canReply}<button class="act first" disabled={!point || seeking || !loaded} onclick={reply}>Reply to Frame</button>{/if}
    </footer>
  {/if}
</dialog>

<style>
  dialog { width: 100%; height: 100%; max-width: none; max-height: none; border: 0; padding: var(--safe-top, 0px) var(--safe-right, 0px) var(--foot, 0px) var(--safe-left, 0px); color: var(--ink); background: var(--page); }
  dialog[open] { display: flex; flex-direction: column; }
  header, footer, .timeline { display: flex; align-items: center; gap: 12px; }
  header { padding: 8px 12px 8px var(--side); justify-content: space-between; font-size: var(--t-title); }
  .stage { flex: 1; display: grid; place-items: center; container-type: size; position: relative; }
  .image { position: relative; width: min(100cqw, calc(100cqh * var(--aspect))); aspect-ratio: var(--aspect); overflow: hidden; border-radius: 0; cursor: crosshair; visibility: hidden; outline-offset: -2px; }
  .image.loaded { visibility: visible; }
  video { position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none; }
  .ring { position: absolute; transform: translate(-50%, -50%); width: 36px; height: 36px; border-radius: 50%; border: 4px solid #175fc4; box-shadow: 0 0 0 2px #fff, inset 0 0 0 2px #fff; pointer-events: none; }
  footer { margin: 0 auto; width: min(100%, 900px); padding: 12px var(--side); flex-wrap: wrap; justify-content: center; }
  .timeline { flex: 1 1 280px; min-width: 0; }
  input { flex: 1; min-width: 0; height: 44px; accent-color: var(--button); }
  input:focus-visible { outline: 2px solid var(--accent); border-radius: var(--item); }
  time { font-variant-numeric: tabular-nums; color: var(--secondary); }
  .loading { position: absolute; }
  .error { margin: auto; display: flex; align-items: center; flex-direction: column; gap: 16px; text-align: center; padding: 16px; }
</style>
