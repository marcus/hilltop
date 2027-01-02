<script lang="ts">
  import { isActive, isMe } from '../lib/chats'
  import { files } from '../lib/files.svelte'
  import * as hilltop from '../lib/hilltop'
  import { clean } from '../lib/markdown'
  import { markup } from '../lib/markup.svelte'
  import { store } from '../lib/store.svelte'
  import type { Author, Chat, Message } from '../lib/types'
  import Glyph from './Glyph.svelte'

  let { place, chat, thread }: { place: string; chat: Chat; thread?: string } = $props()
  const group = $derived(store.groupTitle(chat))
  const line = $derived(store.drafts[place]?.trim().split(/\r?\n/, 1)[0])
  const waiting = $derived(files.in(place)), picture = $derived(waiting.find(f => f.url))
  let author = $state<Author>()
  $effect(() => {
    if (!thread) return
    const known = store.messages.get(place)?.[0]?.from ?? store.messages.get(chat.id)?.find(m => m.id === thread)?.from
    author = known
    if (known || !isActive(chat)) return
    let current = true
    void hilltop.run<Message[]>(['messages', chat.id, '--local', '--thread', thread, '--limit', '1'])
      .then(list => { if (current) author = list[0]?.from }).catch(() => {})
    return () => { current = false }
  })
</script>

<span class="about">
  <b>{chat.title}{group ? ' · ' + group : ''}</b>
  {#if thread}<small>{author ? isMe(author) ? 'Your thread' : 'Thread with ' + author.name : 'Thread'}</small>{/if}
  {#if line}<span>{clean(line)}</span>{/if}
  {#if waiting[0]}<small class="file"><Glyph name="clip" size={12} /><span class="line">{waiting.length === 1 ? clean(waiting[0].name) : waiting.length + ' files'}</span></small>{/if}
</span>
{#if picture}<img src={markup.stills.get(picture.id) ?? picture.url} alt="" loading="lazy" />{/if}

<style>
  .about { flex: 1; min-width: 0; display: grid; grid-template-columns: minmax(0, 1fr); gap: 2px; color: var(--ink); font-size: var(--t-second); text-align: start; }
  b { font-weight: 600; font-size: var(--t-control); }
  b, .about > span, small:not(.file) { overflow-wrap: anywhere; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; }
  small { color: var(--secondary); font-size: var(--t-detail); }
  .file { display: flex; align-items: center; gap: 4px; min-width: 0; }
  img { width: 52px; height: 52px; object-fit: contain; border-radius: 8px; background: var(--code); }
</style>
