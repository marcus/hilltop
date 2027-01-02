<script lang="ts">
  import { canReact, isActive, isMe, list } from '../lib/chats'
  import { fly, still } from '../lib/motion'
  import { stays } from '../lib/press'
  import { photoHere } from '../lib/icons'
  import { choice, reactions } from '../lib/reactions.svelte'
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
  const art = (r: Reaction) => chat.art?.find(a => a.id === r.art)
  const label = (r: Reaction) => art(r)?.name ?? r.emoji
  const spoken = (r: Reaction) => r.by.length === 1 ? `${label(r)}, ${r.mine ? 'you' : names(r)}` : `${label(r)}, ${r.by.length} people${r.mine ? ', including you' : ''}`

  // History is already there. After that, one that was picked flies to its place, any other grows in it, and a number goes up or down.
  let row = $state<HTMLElement>(), had: Map<string, number> | undefined
  $effect(() => {
    const was = had
    had = new Map(all.map(r => [choice(r), r.by.length]))
    if (!was || still()) return
    for (const [i, r] of all.entries()) {
      const before = was.get(choice(r)), now = r.by.length, pill = row?.children[i], emoji = pill?.firstElementChild as HTMLElement | undefined
      if (before === now || !pill || !emoji) continue
      const from = reactions.caught(message, thread, choice(r)), up = before === undefined || now > before
      if (before === undefined) pill.animate([{ opacity: 0, transform: 'scale(0.6)', transformOrigin: 'left' }, { transformOrigin: 'left' }], { duration: 240, easing: 'ease-out' })
      else pill.querySelector('b')?.animate([{ opacity: 0, transform: `translateY(${up ? 8 : -8}px)` }, {}], { duration: 160, easing: 'ease-out' })
      if (!from) continue
      // Nothing waits there for the first one.
      if (before === undefined) emoji.animate([{ opacity: 0 }, { opacity: 0 }], 320)
      // Its place is known once the conversation has made room.
      queueMicrotask(() => fly(emoji, from))
    }
  })
</script>

{#if all.length || waits && slow}
  <div class="reactions" bind:this={row}>
    {#each all as r (choice(r))}
      <button class={{ mine: r.mine }} title={r.art ? label(r) + ", " + names(r) : names(r)} aria-label={spoken(r)} aria-pressed={r.mine === true} aria-disabled={!can} onmousedown={stays} onclick={() => { if (can) reactions.toggle(r, message, thread) }}>{#if r.art && photoHere(art(r)?.picture)}<img src={photoHere(art(r)?.picture)} alt="" />{:else}<span>{r.emoji}</span>{/if}{#if r.by.length > 1}<b>{r.by.length}</b>{/if}</button>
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
  /* The part to press is higher than what you see. */
  :global(.phone) .reactions { gap: 6px; margin: 0; } :global(.phone) button { position: relative; min-width: 44px; min-height: 34px; padding: 4px 12px; justify-content: center; border-radius: calc(17px * var(--round)); } :global(.phone) button::after { content: ''; position: absolute; inset: -7px -3px; }
  img { width: 20px; height: 20px; border-radius: calc(28% * var(--round)); }
  :global(.phone) img { width: 28px; height: 28px; }
  button span { max-width: 160px; overflow: hidden; text-overflow: ellipsis; }
  b { font-size: var(--t-second); font-weight: 500; font-variant-numeric: tabular-nums; color: var(--secondary); } .mine b { font-weight: 600; color: var(--selection-accent); }
  .reactions > span { padding-left: 4px; font-size: var(--t-second); color: var(--secondary); }
</style>
