<script lang="ts">
  import { brief, countOf } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import type { Chat, Replies } from '../lib/types'

  /** Under a message with replies: who wrote them, how many and when the last one came. Also whether one of yours couldn't be sent. */
  let { chat, replies, open }: { chat: Chat; replies: Replies; open: () => void } = $props()
</script>

<button title="Open Thread" onclick={open}>
  {#if replies.count}
    <span class="faces">{#each replies.from as a (idOf(a))}{const f = $derived(faceOf(chat, a))}<img src={picture(f.icon, f.kind, f.photo, store.dark)} alt="" decoding="sync" />{/each}</span>
    <b class={{ new: replies.unread }}>{countOf(replies.count)}</b>
  {/if}
  {#if replies.failed}<b class="failed">{replies.failed === 1 ? 'Reply not sent' : `${replies.failed} replies not sent`}</b>{/if}
  <time>{brief(replies.last_at, store.now)}</time>
  {#if replies.unread}<i><span class="unseen">New</span></i>{/if}
</button>

<style>
  button { justify-self: start; display: flex; align-items: center; gap: 6px; height: 24px; margin: -2px 0; font-size: var(--t-second); white-space: nowrap; }
  button:hover b { text-decoration: underline; }
  .faces { display: flex; gap: 3px; } img { width: 16px; height: 16px; }
  b { font-weight: 500; color: var(--accent); } .new { font-weight: 600; } .failed { color: var(--alert); }
  time { font-size: var(--t-detail); color: var(--secondary); }
  :global(.phone) button { height: auto; min-height: 44px; gap: 8px; margin: -6px 0; flex-wrap: wrap; } :global(.phone) img { width: 20px; height: 20px; }
  i { width: 8px; height: 8px; border-radius: 50%; background: var(--accent); }
</style>
