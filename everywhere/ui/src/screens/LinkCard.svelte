<script lang="ts">
  import { onDestroy } from 'svelte'
  import { files } from '../lib/files.svelte'
  import { openLink, playerAt } from '../lib/hilltop'
  import { isBeside, plays, shape } from '../lib/previews'
  import { previews } from '../lib/previews.svelte'
  import type { Attachment, LinkPreview, Message } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import { watched } from './Picture.svelte'

  /** The page behind a link, under the words. The site hears from this computer only when someone opens it or presses play. */
  let { message, preview, thread }: { message: Message; preview: LinkPreview; thread?: string } = $props()
  const me = $derived(`${thread ?? ''}/${message.id}`), playing = $derived(previews.playing === me), beside = $derived(isBeside(preview))
  const file = $derived<Attachment | undefined>(preview.picture && { id: preview.picture.id, name: '', size: 0, picture: true, width: preview.picture.width, height: preview.picture.height })
  const src = $derived(preview.picture && files.shown.get(preview.picture.id))
  const visible = $derived.by(() => { const f = file, m = message; return f && watched(on => on ? files.appear(f, m) : files.leave(f)) })
  let player = $state<string>()

  const open = () => void openLink(preview.url)
  /** A site can refuse to play here. Then its page can. */
  function failed() { stop(); open() }
  function stop() { if (previews.playing === me) previews.playing = undefined }
  /** A Linux computer may not have the parts that play one. */
  const able = () => ['video/mp4; codecs="avc1.42E01E"', 'video/webm; codecs="vp9"'].some(kind => window.MediaSource?.isTypeSupported(kind))
  async function play() {
    if (preview.player) { player = !able() ? '' : await playerAt(preview.player).catch(() => ''); if (!player) { open(); return } }
    previews.playing = me
  }
  /** Nobody hears a video they can't see. */
  const onStage = watched(on => { if (!on && !document.fullscreenElement) stop() })
  onDestroy(stop)
</script>

{#snippet picture()}{#if src}<img {src} class={{ tall: (file?.height ?? 0) > (file?.width ?? 0) }} alt="" decoding="async" draggable="false" />{/if}{/snippet}

<div class={['card', { beside }]} {@attach visible}>
  {#if !beside && (preview.picture || plays(preview))}
    <div class="stage" {@attach onStage} style:aspect-ratio={shape(preview)}>
      {#if playing && player}
        <!-- A title would come up over the video. -->
        <!-- svelte-ignore a11y_missing_attribute -->
        <iframe src={player} aria-label={preview.title ?? 'Video'} allow="autoplay; fullscreen; encrypted-media; picture-in-picture" sandbox="allow-scripts allow-same-origin allow-presentation"></iframe>
      {:else if playing && preview.video}
        <!-- svelte-ignore a11y_media_has_caption, a11y_autoplay -->
        <video src={preview.video} controls autoplay onerror={failed}></video>
      {:else if plays(preview)}<button aria-label="Play {preview.title ?? 'Video'}" onclick={play}>{@render picture()}<span class="play"><Glyph name="play" size={24} /></span></button>
      {:else}<button tabindex="-1" aria-hidden="true" onclick={open}>{@render picture()}</button>{/if}
    </div>
  {/if}
  <button class="about" title={preview.url} onclick={open}>
    {#if beside}<span class="side">{@render picture()}</span>{/if}
    <span class="says">{#if preview.title}<b>{preview.title}</b>{/if}{#if preview.text}<span class="line text">{preview.text}</span>{/if}{#if preview.host}<small class="line"><bdi>{preview.host}</bdi></small>{/if}</span>
  </button>
</div>

<style>
  /* The next message keeps its distance, so its words don’t read as this card’s. */
  .card { width: 320px; max-width: 100%; margin-bottom: 6px; overflow: hidden; border-radius: var(--row); background: var(--code); }
  .stage { position: relative; background: var(--control); }
  .stage button { position: relative; display: block; width: 100%; height: 100%; } iframe, video { display: block; width: 100%; height: 100%; border: 0; background: #000; }
  img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; animation: come var(--quick) ease-out; } .tall { object-position: top; }
  /* It looks the same on any picture, light or dark. */
  .play { position: absolute; inset: 0; margin: auto; width: 52px; height: 52px; display: grid; place-items: center; border-radius: 50%; background: rgb(0 0 0 / 0.6); color: #fff; }
  .about { width: 100%; display: flex; text-align: left; }
  .side { position: relative; width: 88px; flex: none; background: var(--control); }
  .says { flex: 1; min-width: 0; padding: 10px 12px; display: grid; gap: 2px; line-height: 1.35; }
  b { font-size: var(--t-control); font-weight: 500; color: var(--ink); display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; overflow-wrap: anywhere; }
  .text { font-size: var(--t-second); color: var(--secondary); }
  /* The end of a long name says where a link goes, so the beginning is what's left out. */
  small { font-size: var(--t-detail); color: var(--secondary); direction: rtl; text-align: left; }
  @keyframes come { from { opacity: 0; } }
</style>
