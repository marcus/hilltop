<script lang="ts">
  import { askedInto, isMe, others } from '../lib/chats'
  import { store } from '../lib/store.svelte'
  import type { Chat, GroupInvitation, Message } from '../lib/types'
  import Tile from './Tile.svelte'

  /** Someone you know asks you into a group, or you ask them. In place of the words and the link that say the same. */
  let { chat, message, invitation }: { chat: Chat; message: Message; invitation: GroupInvitation } = $props()
  const title = $derived(askedInto(message)), mine = $derived(!!message.from && isMe(message.from)), there = $derived(store.chat(invitation.chat))
  const line = $derived(mine ? `You invited ${others(chat).find(m => m.kind === 'person')?.name ?? 'someone'}` : `${message.from?.name ?? 'Someone'} invited you`)
  let joining = $state(false), problem = $state<string>()
  async function join() {
    if (joining) return
    joining = true; problem = undefined
    problem = await store.joinAsked(message)
    joining = false
  }
</script>

<section class="invitation" aria-label="{line} to {title}">
  <!-- Its icon is for those in it. -->
  <Tile group={store.group(invitation.group) ?? { id: invitation.group, title: invitation.title || '?' }} size={44} />
  <div class="says"><h3>{title}</h3><p>{line}</p></div>
  {#if there}<button class="act" onclick={() => store.show(there.id)} aria-label="Open {title}">Open</button>
  {:else if !mine}<button class="act first" disabled={joining} onclick={() => void join()} aria-label="Join {title}">{joining ? 'Joining…' : 'Join'}</button>{/if}
  {#if problem}<p class="problem" role="alert">{problem}</p>{/if}
</section>

<style>
  .invitation { width: fit-content; min-width: min(320px, 100%); max-width: min(100%, 30em); margin: 2px 0 6px; padding: 12px 16px 12px 12px; display: flex; flex-wrap: wrap; align-items: center; gap: 12px; border-radius: var(--row); background: var(--code); }
  .says { flex: 1 1 8em; min-width: 0; overflow-wrap: anywhere; } h3 { font-size: var(--t-heading); font-weight: 600; line-height: 1.3; } p { font-size: var(--t-second); color: var(--secondary); }
  .act { min-height: 32px; padding: 5px 16px; font-size: var(--t-control); } .problem { flex-basis: 100%; color: var(--alert); }
  :global(.phone) .act { min-height: 48px; padding: 8px 20px; }
</style>
