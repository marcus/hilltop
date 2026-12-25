<script lang="ts">
  import type { SharedKind } from '../lib/shared'
  import { shared } from '../lib/shared.svelte'
  import type { Chat } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** The way from Chat Info to everything shared in the chat. It isn't there when there is nothing. */
  let { chat, open }: { chat: Chat; open: (kind: SharedKind) => void } = $props()
  $effect(() => { void shared.refresh(chat) })
  const first = $derived(shared.kinds(chat.id)[0])
</script>

{#if first}<button onclick={() => open(first)}><span class="icon"><Glyph name={first === 'links' ? 'link' : first === 'files' ? 'file' : 'photos'} /></span><b>{shared.title(chat.id)}</b><span class="end"><Glyph name="forward" size={14} /></span></button>{/if}

<style>
  button { width: 100%; min-height: 24px; display: flex; align-items: center; gap: 10px; }
  .icon { width: 22px; display: grid; place-items: center; } b { flex: 1; font-size: var(--t-control); font-weight: 500; }
  .end { width: 24px; display: grid; place-items: center; color: var(--secondary); }
</style>
