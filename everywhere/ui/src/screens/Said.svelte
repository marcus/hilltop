<script lang="ts">
  import { isMe } from '../lib/chats'
  import { faceOf, picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import type { Answer, Chat } from '../lib/types'
  import Blocks from './Blocks.svelte'

  /** What someone answered in words. A long answer shows its first lines and opens in its place. */
  let { chat, id, answer, names, opening }: { chat: Chat; id: string; answer: Answer; names: string[]; opening: () => void } = $props()
  const face = $derived(faceOf(chat, answer.from)), who = $derived(isMe(answer.from) ? 'You' : answer.from.label), open = $derived(store.opened.has(id))
  let words = $state<HTMLElement>(), more = $state(false)
  // Folding has to save more than a line.
  $effect(() => {
    if (open || !words) return
    const el = words, look = () => { more = el.scrollHeight > parseFloat(getComputedStyle(el).lineHeight) * 6.5 }, watch = new ResizeObserver(look)
    look(); watch.observe(el); for (const c of el.children) watch.observe(c)
    return () => watch.disconnect()
  })
</script>

<div class="said">
  <img src={picture(face.icon, face.kind, face.photo, store.dark)} title={who} alt="{who}:" decoding="sync" />
  <div class="all">
    <div class={['words', { folded: !open, more: more && !open }]} bind:this={words}><Blocks {id} text={answer.text!} {names} {opening} /></div>
    {#if more && !open}<button class="link" onclick={() => { opening(); store.opened.add(id) }}>Show All</button>{/if}
  </div>
</div>

<style>
  .said { display: flex; gap: 8px; } img { width: 20px; height: 20px; flex: none; margin-top: calc((1.45em - 20px) / 2); }
  .all { flex: 1; min-width: 0; } .words { display: grid; grid-template-columns: minmax(0, 1fr); gap: 7px; }
  .folded { max-height: calc(1.45em * 6.5); overflow: hidden; } .more { max-height: calc(1.45em * 4); mask-image: linear-gradient(#000 calc(100% - 1.45em), rgb(0 0 0 / 0.15)); }
  .link { font-size: var(--t-control); }
</style>
