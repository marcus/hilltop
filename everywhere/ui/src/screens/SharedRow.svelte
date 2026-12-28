<script lang="ts">
  import type { SharedKind } from '../lib/shared'
  import { shared } from '../lib/shared.svelte'
  import type { Chat } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** The way from Chat Info to everything shared in the chat. It isn't there when there is nothing. */
  let { chat, open }: { chat: Chat; open: (kind: SharedKind) => void } = $props()
  const first = $derived(shared.kinds(chat.id)[0])
</script>

{#if first}<button onclick={() => open(first)}><span class="icon"><Glyph name={first === 'links' ? 'link' : first === 'files' ? 'file' : 'photos'} /></span><b>{shared.title(chat.id)}</b><span class="end"><Glyph name="forward" size={14} /></span></button>{/if}

<style>
  button { width: 100%; min-height: 36px; display: flex; align-items: center; gap: 12px; padding: 4px 8px; } button:hover { background: var(--hover); }
  .icon { margin-left: 2px; display: grid; place-items: center; } b { flex: 1; font-weight: 500; }
  .end { display: grid; place-items: center; color: var(--secondary); }
  :global(.phone) button { min-height: 52px; gap: 16px; }
</style>
