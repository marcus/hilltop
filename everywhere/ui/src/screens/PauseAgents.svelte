<script lang="ts">
  import { stays } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** For everyone in the chat, threads too. The words go when there is little room, and the symbol says it. */
  let { chat }: { chat: Chat } = $props()
  const paused = $derived(chat.agents_paused === true), action = $derived(paused ? 'Resume Agents' : 'Pause Agents')
</script>

<button class={{ paused }} title={action} aria-label={action} onmousedown={stays} onclick={() => void store.pause(chat.id, !paused)}>
  <Glyph name={paused ? 'resume' : 'pause'} />
  <!-- As wide as the longer of the two, so nothing beside it moves. -->
  <span><b class={{ away: paused }}>Pause Agents</b><b class={{ away: !paused }}>Agents Paused</b></span>
</button>

<style>
  button { flex: none; min-width: 28px; height: 28px; display: flex; align-items: center; justify-content: center; gap: 6px; padding: 0 5px; color: var(--secondary); border-radius: calc(14px * var(--round)); }
  button:hover { background: color-mix(in srgb, var(--control), transparent 30%); }
  button:active { transform: scale(0.97); }
  .paused { color: var(--accent); }
  span { display: none; font-size: var(--t-second); }
  b { grid-area: 1 / 1; font-weight: 500; white-space: nowrap; } .away { visibility: hidden; }
  @container tools (min-width: 32em) { span { display: grid; } }
</style>
