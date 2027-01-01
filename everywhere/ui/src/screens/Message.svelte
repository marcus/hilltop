<script lang="ts">
  import { clock, isMe, ownership, threadOf, type Overlooked } from '../lib/chats'
  import { keepSelected, pressed } from '../lib/clipboard'
  import { answerTo, showChoices } from '../lib/choices'
  import { canMentionEveryone } from '../lib/groups'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { files } from '../lib/files.svelte'
  import { phone } from '../lib/phone'
  import { linked } from '../lib/previews'
  import { reactions } from '../lib/reactions.svelte'
  import { store, type Landing } from '../lib/store.svelte'
  import type { Chat, Message } from '../lib/types'
  import Blocks from './Blocks.svelte'
  import Beside from './Beside.svelte'
  import Dots from './Dots.svelte'
  import EditBox from './EditBox.svelte'
  import Files from './Files.svelte'
  import Glyph from './Glyph.svelte'
  import InvitationCard from './InvitationCard.svelte'
  import Landed from './Landed.svelte'
  import LinkCard from './LinkCard.svelte'
  import Announcement from './Announcement.svelte'
  import Question from './Question.svelte'
  import Reactions from './Reactions.svelte'
  import Summary from './Summary.svelte'

  let { chat, message, thread, continues, comes, landed, editing = false, unseen, how, opening, turn }: { chat: Chat; message: Message; thread?: string; continues: boolean; comes?: 'someone' | 'dots' | 'box'; landed?: Landing; editing?: boolean; unseen?: Overlooked; how: (button: HTMLButtonElement) => void; opening: () => void; turn: (by: number) => void } = $props()

  const names = $derived([...new Set([...(message.mentions ?? []), ...chat.members].map(m => m.name).concat(message.everyone || canMentionEveryone(chat) ? ['everyone'] : []))])
  const face = $derived(message.from ? faceOf(chat, message.from) : { icon: '', kind: 'person' as const, name: '' })
  const mine = $derived(!!message.from && isMe(message.from))
  const member = $derived(message.from && chat.members.find(m => idOf(m) === idOf(message.from!)))
  const whose = $derived.by(() => {
    const m = member
    return m ? ownership(m) : message.from?.agent ? 'agent' : ''
  })
  const quoted = $derived.by(() => {
    const r = message.reply_to
    if (!r) return
    const m = r.seat ? chat.members.find(m => idOf(m) === r.seat + '/' + (r.agent ?? '')) : chat.members.find(m => m.label === r.from)
    return m ? isMe(m) ? 'You' : m.name : r.from
  })
  /** On a phone a message is pressed to read its thread. What can be pressed in it goes first. */
  function read(e: MouseEvent) { if (phone && !editing && !(e.target as Element).closest('a, button, video, .edit, .choice, .field, .writing') && answerTo(chat, message, thread)) store.openThread(threadOf(message)) }
  // The pointer is on it, or the keyboard is.
  let over = $state(false), on = $state(false)

  // Waiting is only worth a word when it takes a moment.
  let slow = $state(false)
  $effect(() => {
    if (!message.pending || message.failed) { slow = false; return }
    // A preview or a file takes a moment, and a file shows how far it is. This is for when nothing is moving, as when it waits for one you sent before it.
    const sent = !!message.files && files.areSent(message)
    if (!sent && message.files?.some(f => files.sending.has(f.id))) { slow = false; return }
    const t = setTimeout(() => (slow = true), sent ? 3000 : Math.max(0, message.at + (message.files || linked(message.text) ? 3000 : 1500) - Date.now()))
    return () => clearTimeout(t)
  })
</script>

<!-- svelte-ignore a11y_no_noninteractive_element_interactions, a11y_click_events_have_key_events -->
<article class={[comes, { continues }]} data-id={message.id} tabindex="-1" onmousedown={pressed} onclick={read} oncontextmenu={e => { e.preventDefault(); keepSelected(); showChoices({ chat, message, thread, on: e.target as Element }, e.clientX, e.clientY) }} onpointerenter={() => (over = true)} onpointerleave={() => (over = false)} onfocusin={() => (on = true)} onfocusout={() => (on = false)} aria-label="{mine ? 'You' : message.from?.label ?? 'Former member'}, {clock(message.at)}{message.edited ? ', Edited' : ''}{unseen ? `, ${unseen.words}` : ''}">
  {#if landed}{#key landed}<Landed {landed} />{/key}{/if}
  {#if !continues}
    {#if member}
      <button class="face" aria-label="Show {member.name}’s Profile" onclick={() => (store.memberPage = { room: chat.id, member: idOf(member!) })}><img src={picture(face.icon, face.kind, face.photo, store.dark)} alt="" decoding="sync" /></button>
    {:else}<img class="face" src={picture(face.icon, face.kind, face.photo, store.dark)} alt="" decoding="sync" />{/if}
  {/if}
  <div class="body">
    {#if comes === 'dots'}<div class="was"><Dots moving={false} /></div>{/if}
    {#if !continues}
      <header>
        <b class={{ mine }}>{mine ? 'You' : message.from?.name ?? 'Former member'}</b>
        {#if whose}<span class="whose">{whose}</span>{/if}
        <time>{clock(message.at)}{#if message.edited}<span>Edited</span>{/if}</time>
        {#if message.reply_to && !thread}<button class="quote line" title="Open Thread" onclick={() => store.openThread(threadOf(message))}><Glyph name="reply" size={12} /><span class="line">{quoted ?? 'Earlier message'}{#if quoted && message.reply_to.excerpt}<em>{message.reply_to.excerpt}</em>{/if}</span></button>{/if}
      </header>
    {/if}
    {#if message.deleted}<p class="deleted">Message deleted</p>
    {:else if editing}<EditBox {message} {thread} {turn} />
    {:else if message.question}<Question {chat} {message} question={message.question} {thread} {names} {opening} {turn} />
    {:else if message.invitation}<InvitationCard {chat} {message} invitation={message.invitation} />
    {:else if message.announcement}<Announcement {message} news={message.announcement} {thread} {names} {opening} />
    {:else}
      <Blocks id={message.id} text={message.text} {names} {opening} />
    {/if}
    {#if message.files?.some(f => !f.placed)}<Files {message} files={message.files.filter(f => !f.placed)} {thread} />{/if}
    {#if message.preview}<LinkCard {message} preview={message.preview} {thread} />{/if}
    {#if message.failed}
      <div class="failed"><span>Not sent. {message.failed}</span><button onclick={() => store.again(message)}>Try Again</button><button onclick={() => store.takeBack(message)}>Delete</button></div>
    {:else if slow}<div class="waiting">Waiting to send</div>{/if}
    {#if unseen}
      <div class="not-seen">
        <span>{unseen.words}</span>
        {#if unseen.help}<button class="link" aria-haspopup="dialog" onclick={e => how(e.currentTarget)}>How to Help</button>{/if}
      </div>
    {/if}
    <Reactions {chat} {message} {thread} />
    {#if !thread && (message.replies?.count || message.replies?.failed)}<Summary {chat} replies={message.replies} open={() => store.openThread(threadOf(message))} />{/if}
  </div>
  {#if !phone && !editing && !message.deleted && (over || on || reactions.isFor(message, thread))}<Beside {chat} {message} {thread} />{/if}
</article>

<style>
  article { display: flex; gap: var(--gutter); padding: 2px 0; margin-top: 11px; position: relative; font-size: var(--t-message); line-height: 1.45; user-select: text; -webkit-user-select: text; }
  article.continues { margin-top: 0; padding-left: calc(var(--icon) + var(--gutter)); }
  /* The one the keyboard is on. Wider than the words, so they don't move. */
  article:focus::before { content: ''; position: absolute; inset: -4px -10px; background: var(--code); border-radius: var(--row); z-index: -1; }
  article:focus { outline: 0; }
  article:focus :global(:is(.block, .question, .news, .invitation, .reactions button:not(.mine))) { background: color-mix(in srgb, var(--code), var(--ink) 6%); }
  button.face { position: relative; border-radius: 50%; }
  button.face img { width: 100%; height: 100%; }
  :global(.phone) button.face::before { content: ''; position: absolute; inset: -6px; }
  .face { width: var(--icon); height: var(--icon); flex: none; margin-top: 2px; }
  .body { flex: 1; min-width: 0; display: grid; grid-template-columns: minmax(0, 1fr); gap: 7px; justify-items: stretch; align-content: start; }
  header { display: flex; flex-wrap: wrap; align-items: baseline; gap: 6px; margin-bottom: -5px; min-width: 0; }
  header b { font-weight: 600; white-space: nowrap; }
  header .mine { color: var(--accent); }
  .whose { font-size: var(--t-second); color: var(--secondary); white-space: nowrap; }
  time { font-size: var(--t-detail); color: var(--secondary); white-space: nowrap; } time span { margin-left: 6px; }
  .quote { display: flex; align-items: center; gap: 4px; align-self: center; font-size: var(--t-second); color: var(--secondary); max-width: 320px; }
  .quote em { font-style: normal; margin-left: 5px; }
  .failed { display: flex; flex-wrap: wrap; gap: 2px 12px; font-size: var(--t-second); color: var(--alert); } .failed button { color: var(--accent); }
  .waiting { font-size: var(--t-second); color: var(--secondary); }
  .deleted { color: var(--secondary); }
  .not-seen { display: flex; flex-wrap: wrap; align-items: center; gap: 0 8px; overflow-wrap: anywhere; font-size: var(--t-detail); color: var(--secondary); animation: appear var(--quick) ease-out; }
  /* What wasn't there fades in. Your words were, in the box, and so were an icon and a name with three dots under it. */
  .someone, .box .face, .box header { animation: appear 0.24s ease-out; }
  .dots .body > :global(:not(header, .was)) { animation: appear 0.16s ease-out 0.08s backwards; }
  /* The dots come to rest on the line, and then the words are there. */
  .was { position: absolute; top: calc(2px + 1.45em + 2px); opacity: 0; animation: rest 0.16s ease-out; } .continues .was { top: 2px; }
  /* A phone. Holding brings the menu, so no word is ever selected by it. */
  :global(.phone) {
    article { user-select: none; -webkit-user-select: none; margin-top: 14px; } article.continues { margin-top: 2px; }
    article:focus:not(:focus-visible)::before { display: none; }
    article:active:not(:has(:is(button, a, .edit, .choice, .field, .writing):active)) { opacity: 0.72; transition: opacity 0.12s ease-out 0.08s; }
    header b { white-space: normal; overflow-wrap: anywhere; }
    .quote { max-width: 100%; min-height: 32px; margin: -6px 0; }
    .failed button { min-height: 48px; margin: -8px 0; padding: 0 4px; }
  }
  /* With very large words they get the whole width, and the icon stands beside the name. */
  :global(.phone.large) {
    article { display: grid; grid-template-columns: auto minmax(0, 1fr); align-items: center; gap: 7px var(--gutter); } article.continues { padding-left: 0; }
    .body { display: contents; } .body > :global(*) { grid-column: 1 / -1; } .body > header { grid-column: 2; margin: 0; } .was { top: calc(100% - 1.45em); } .face { margin: 0; }
  }
  @keyframes appear { from { opacity: 0; } }
  @keyframes rest { from { opacity: 0.7; transform: translateY(-5px); } }
</style>
