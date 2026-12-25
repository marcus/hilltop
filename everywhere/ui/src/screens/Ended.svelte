<script lang="ts">
  import { onlyOnce } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'

  /** Where the message box was, in a chat you're no longer in. */
  let { chat }: { chat: Chat } = $props()
  // This comes where Leave Chat and Send just were, so a press that was meant for one of them does nothing here.
  const since = performance.now()
  function remove() { if (performance.now() - since < 700) return; onlyOnce(); void store.forget(chat.id) }
</script>

<footer>
  {#if store.problem}<p class="problem" role="alert">{store.problem}</p>{/if}
  <p>{chat.note ?? 'You’re no longer in this chat.'}</p><button class="act" onclick={remove}>Delete Chat</button>
</footer>

<style>
  footer { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 12px; padding: 14px var(--side); color: var(--secondary); }
  p { flex: 1 1 200px; } .problem { flex-basis: 100%; font-size: var(--t-second); color: var(--alert); } button { color: var(--ink); }
</style>
