<script lang="ts">
  import { brief, isMe, newsOf, says, threadOf } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import type { Chat, Message } from '../lib/types'

  /** At the end of the chat, so that nobody misses an answer because it went in a thread. */
  let { chat, first }: { chat: Chat; first: Message } = $props()
</script>

<button title="Open Thread" onclick={() => store.openThread(threadOf(first))}>
  {#each (first.replies?.from ?? []).filter(a => !isMe(a)) as a (idOf(a))}{const f = $derived(faceOf(chat, a))}<img src={picture(f.icon, f.kind, f.photo, store.dark)} alt="" decoding="sync" />{/each}
  <b>{newsOf(first)}</b><span class="line">{says(first)}</span><time>{brief(first.replies?.last_at ?? first.at, store.now)}</time><i></i>
</button>

<style>
  button { max-width: 100%; display: flex; align-items: center; gap: 6px; height: 24px; font-size: var(--t-second); }
  button:hover b { text-decoration: underline; }
  img { width: 16px; height: 16px; margin-right: -3px; }
  b { flex: none; margin-left: 3px; font-weight: 600; color: var(--accent); } span { color: var(--secondary); }
  time { flex: none; font-size: var(--t-detail); color: var(--secondary); }
  :global(.phone) button { height: 48px; gap: 8px; } :global(.phone) img { width: 20px; height: 20px; }
  i { flex: none; width: 8px; height: 8px; border-radius: 50%; background: var(--accent); }
</style>
