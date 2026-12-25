<script lang="ts">
  import { canReact } from '../lib/chats'
  import { answerTo } from '../lib/choices'
  import { reactions } from '../lib/reactions.svelte'
  import type { Chat, Message } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** What people do most, where you finish reading. The margin is kept free for it, so it never covers a word. */
  let { chat, message, thread }: { chat: Chat; message: Message; thread?: string } = $props()
  const answer = $derived(answerTo(chat, message, thread)), asked = $derived(reactions.isFor(message, thread))
  const still = (e: MouseEvent) => e.preventDefault()
  // The emoji open from here, also when they were asked for in the menu.
  let button = $state<HTMLElement>()
  $effect(() => { if (asked && button) reactions.anchor = button })
</script>

<div class="beside"><div>
  {#if canReact(chat, message)}<button class={{ asked }} bind:this={button} title="React" aria-label="React" aria-haspopup="dialog" tabindex="-1" onmousedown={still} onclick={() => reactions.ask(message, thread)}><Glyph name="smile" size={16} /></button>{/if}
  {#if answer}<button class="answer" title="Reply in Thread" aria-label="Reply in Thread" tabindex="-1" onmousedown={still} onclick={answer}><Glyph name="reply" size={16} /></button>{/if}
</div></div>

<style>
  .beside { position: absolute; inset: 0 0 0 auto; display: flex; align-items: flex-end; pointer-events: none; }
  /* In a message taller than the window it stays at the bottom of the part you can see. */
  .beside > div { position: sticky; bottom: 12px; display: flex; gap: 4px; pointer-events: auto; }
  button { width: 28px; height: 28px; display: grid; place-items: center; color: var(--secondary); border-radius: var(--pill); }
  button:hover, .asked { background: var(--control); color: var(--ink); }
  button:active { transform: scale(0.97); }
  /* Where there's room for one, this one stays in the menu. */
  @container (max-width: 409px) { .answer { display: none; } }
</style>
