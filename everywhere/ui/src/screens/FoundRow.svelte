<script lang="ts">
  import { brief, isMe } from '../lib/chats'
  import type { FoundMessage } from '../lib/found'
  import { faceOf, picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** A message that a search found: who, when, where, and the words around the match. */
  let { found, chat, group, stacks }: { found: FoundMessage; chat: Chat; group?: string; stacks: boolean } = $props()
  const face = $derived(faceOf(chat, found.from)), time = $derived(brief(found.at, store.now))
</script>

<img src={picture(face.icon, face.kind, face.photo, store.dark)} alt="" />
<span class={['about', { stacks }]}>
  <span class="both"><b class="line">{isMe(found.from) ? 'You' : found.from.name}</b><time>{time}</time></span>
  <span class="place">{chat.title}{group ? ` · ${group}` : ''}{found.in_chat ? '' : ', in a thread'}</span>
  {#if found.words.length}<span class="words">{#each found.words as w}{#if w.match}<b>{w.text}</b>{:else}{w.text}{/if}{/each}</span>{/if}
  {#each found.files ?? [] as name}<span class="file"><Glyph name="clip" size={12} /><b title={name}><span class="line">{name.slice(0, -8)}</span><span>{name.slice(-8)}</span></b></span>{/each}
</span>

<style>
  img { width: 28px; height: 28px; flex: none; margin-top: 1px; }
  .about { flex: 1; min-width: 0; display: grid; grid-template-columns: minmax(0, 1fr); gap: 2px; font-size: var(--t-second); color: var(--secondary); }
  .both { display: flex; align-items: baseline; gap: 6px; font-size: var(--t-control); } .both b { flex: 1; } .stacks .both { display: grid; gap: 2px; }
  b { font-weight: 600; color: var(--ink); }
  time, .place { font-size: var(--t-detail); }
  .place, .words { overflow: hidden; overflow-wrap: anywhere; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 1; line-clamp: 1; }
  .words, .stacks .place { -webkit-line-clamp: 3; line-clamp: 3; } .stacks .words { -webkit-line-clamp: 5; line-clamp: 5; }
  .file { display: flex; align-items: center; gap: 4px; min-width: 0; } .file b { display: flex; min-width: 0; white-space: pre; }
  :global(.phone) img { width: 40px; height: 40px; }
</style>
