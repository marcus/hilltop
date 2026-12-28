<script lang="ts">
  import { stays } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** Beside Send in a chat where agents answer without their name. It applies to the whole chat, and then it goes. */
  let { chat }: { chat: Chat } = $props()
</script>

<button title="Ask Agents to Wait for Their Name" aria-label="Ask Agents to Wait for Their Name" onmousedown={stays} onclick={() => void store.pause(chat.id, true)}>
  <Glyph name="pause" />
  <span>Ask Agents to Wait</span>
</button>

<style>
  button { flex: none; min-width: 28px; height: 28px; display: flex; align-items: center; justify-content: center; gap: 6px; padding: 0 5px; color: var(--secondary); border-radius: calc(14px * var(--round)); }
  button:hover { background: color-mix(in srgb, var(--control), transparent 30%); }
  button:active { transform: scale(0.97); }
  span { display: none; font-size: var(--t-second); font-weight: 500; white-space: nowrap; }
  :global(.phone) button { height: 48px; margin-bottom: -8px; padding: 0 8px; } :global(.phone) span { display: inline; }
  @container tools (min-width: 32em) { span { display: inline; } }
</style>
