<script lang="ts">
  import { facesOf } from '../lib/chats'
  import { faceOf, picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import type { Chat, Member } from '../lib/types'

  /** One icon for a chat with one other member, two overlapping for more. */
  let { chat, size = 42, only }: { chat: Chat; size?: number; only?: Member[] } = $props()
  const faces = $derived((only ?? facesOf(chat)).slice(0, 2).map(m => faceOf(chat, m)))
</script>

<span class={['faces', { two: faces.length > 1 }]} style:--s="{size}px" aria-hidden="true">
  {#each faces as f}<img src={picture(f.icon, f.kind, f.photo, store.dark)} alt="" decoding="sync" />{/each}
</span>

<style>
  .faces { position: relative; width: var(--s); height: var(--s); flex: none; display: grid; place-items: center; }
  img { width: calc(var(--s) * 40 / 42); height: calc(var(--s) * 40 / 42); }
  .two img { position: absolute; width: calc(var(--s) * 27 / 42); height: calc(var(--s) * 27 / 42); }
  /* The one in front has a gap around it, cut out of the one behind. */
  .two img:first-child { left: 0; top: 0; }
  .two img:last-child { right: 0; bottom: 0; mask: radial-gradient(circle at calc(-1.5 / 27 * 100%) calc(-1.5 / 27 * 100%), transparent calc(var(--s) * 15.5 / 42), #000 calc(var(--s) * 15.5 / 42 + 0.5px)); }
</style>
