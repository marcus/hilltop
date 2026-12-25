<script lang="ts">
  import { canReact, isActive, isMe, list } from '../lib/chats'
  import { reactions } from '../lib/reactions.svelte'
  import type { Chat, Message, Reaction } from '../lib/types'

  /** The emoji under a message, with how many put each there when that is more than one. Pressing one adds yours or takes it off. */
  let { chat, message, thread }: { chat: Chat; message: Message; thread?: string } = $props()
  const can = $derived(canReact(chat, message)), all = $derived(message.reactions ?? [])
  // A message that waits itself says so already. Your last one taken off can still be waiting, with none left to show.
  const waits = $derived(message.reactions_pending === true && isActive(chat) && !message.pending)
  let slow = $state(false)
  $effect(() => { if (!waits) return; const t = setTimeout(() => (slow = true), 600); return () => { clearTimeout(t); slow = false } })
  /** Agents with whose they are. */
  const names = (r: Reaction) => list(r.by.map(a => isMe(a) ? 'You' : a.label))
  const spoken = (r: Reaction) => r.by.length === 1 ? `${r.emoji}, ${r.mine ? 'you' : names(r)}` : `${r.emoji}, ${r.by.length} people${r.mine ? ', including you' : ''}`
</script>

{#if all.length || waits && slow}
  <div class="reactions">
    {#each all as r (r.emoji)}
      <button class={{ mine: r.mine }} title={names(r)} aria-label={spoken(r)} aria-pressed={r.mine === true} aria-disabled={!can} onmousedown={e => e.preventDefault()} onclick={() => { if (can) reactions.toggle(r, message, thread) }}>{r.emoji}{#if r.by.length > 1}<b>{r.by.length}</b>{/if}</button>
    {/each}
    {#if waits && slow}<span>Waiting to send</span>{/if}
  </div>
{/if}

<style>
  .reactions { display: flex; flex-wrap: wrap; align-items: center; gap: 4px; margin-top: -3px; }
  button { min-width: 24px; min-height: 24px; padding: 2px 8px; display: flex; align-items: center; gap: 4px; font-size: var(--t-control); line-height: 1.3; white-space: nowrap; background: var(--code); border-radius: calc(12px * var(--round)); user-select: none; -webkit-user-select: none; }
  button:not([aria-disabled='true']):active { transform: scale(0.97); }
  /* Yours has an outline as well, so nobody has to tell the colors apart. */
  .mine { background: var(--selection); box-shadow: inset 0 0 0 1px var(--accent); }
  b { font-size: var(--t-second); font-weight: 500; font-variant-numeric: tabular-nums; color: var(--secondary); } .mine b { font-weight: 600; color: var(--selection-accent); }
  span { padding-left: 4px; font-size: var(--t-second); color: var(--secondary); }
</style>
