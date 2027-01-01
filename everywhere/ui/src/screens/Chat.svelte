<script lang="ts">
  import { onDestroy, tick } from 'svelte'
  import { canReact, isActive, isTalk, placeOf, threadOf } from '../lib/chats'
  import { showChoices, type Asked } from '../lib/choices'
  import { files } from '../lib/files.svelte'
  import { canWrite, countLine, isOpenChat } from '../lib/groups'
  import { info } from '../lib/info.svelte'
  import { isEmpty } from '../lib/people.svelte'
  import { phone } from '../lib/phone'
  import { reactions } from '../lib/reactions.svelte'
  import { slides } from '../lib/sheet'
  import { store } from '../lib/store.svelte'
  import type { Chat, Message } from '../lib/types'
  import Composer from './Composer.svelte'
  import Ended from './Ended.svelte'
  import Glyph from './Glyph.svelte'
  import HeaderFaces from './HeaderFaces.svelte'
  import JustYou from './JustYou.svelte'
  import Side from './Side.svelte'
  import ThreadEdge from './ThreadEdge.svelte'
  import Tile from './Tile.svelte'
  import Transcript from './Transcript.svelte'

  let { chat, narrow }: { chat: Chat; narrow: boolean } = $props()
  const transcripts = $state<Record<string, Transcript | undefined>>({}), transcript = $derived(transcripts[chat.id])
  let composer = $state<Composer>(), replying = $state<Composer>(), close = $state<HTMLElement>()
  const thread = $derived(store.thread), beside = $derived(!!thread && !narrow), talkOf = $derived(thread ? transcripts[placeOf(chat.id, thread)] : undefined)
  const informed = $derived(info.showing), covered = $derived((!!thread || informed) && narrow)
  // On a phone the thread slides over the chat, which stays there to come back to.
  const under = $derived(phone && !!thread), hidden = $derived(covered && !phone)
  let about = $state<Side>()
  $effect(() => store.cover(covered))
  // A thread takes its place, also when it comes with the chat you go to.
  $effect(() => { if (thread) info.close() })
  // Where Chat Info covers the chat, close it before the phone transcript consumes the destination.
  $effect.pre(() => { if (store.heading && informed && narrow) { info.close(); if (!phone) void tick().then(write) } })
  /** Closes Chat Info or the group's page. The keyboard goes back to the message box if it was in there. */
  function dismiss() { const inside = document.activeElement?.closest('aside'); info.close(); if (inside && !phone) void tick().then(write) }
  const alone = $derived(isEmpty(chat))

  // The chats someone was in and the ones next to this one stay built, so that going there is only a matter of painting.
  const id = $derived(chat.id), group = $derived(store.groupOf(chat))
  /** The group, where the title leads to it. The only chat of one has its name. */
  const home = $derived(chat.direct ? undefined : group), only = $derived(!!home && store.only(home)?.id === id)
  const built = $derived((store.built.includes(id) ? store.built : [...store.built, id]).flatMap(id => store.chat(id) ?? []))
  $effect(() => {
    void id; void store.built; void store.messages.size
    const next = setTimeout(() => store.buildNext(), 120)
    return () => clearTimeout(next)
  })
  // Only the one on screen follows a window that is changing its size.
  let wide = innerWidth
  // The keyboard of a phone makes it lower, and nothing in it has another width then.
  const onlyThis = () => { if (phone && innerWidth === wide) return; wide = innerWidth; if (store.built.length > 1) store.built = [id] }
  onDestroy(() => { store.built = []; info.close() })

  // The keyboard reads the thread when it's in there, or when there is one and it's nowhere else.
  let came: { chat: string; message: string; asked: number } | undefined
  const here = () => informed && narrow ? undefined : talkOf && (narrow || !transcript?.on()) ? talkOf : transcript
  /** Puts the keyboard in the message box. After a thread, back on the message it was opened from. */
  export function write() {
    if (thread) { if (isActive(chat)) { if (!talkOf?.focusEdit()) replying?.focus() } else close?.focus(); return }
    if (informed && narrow) { about?.focus(); return }
    const back = came
    came = undefined
    if (back?.chat === chat.id && back.asked === store.asked) transcript?.to(back.message); else if (!transcript?.focusEdit()) composer?.focus()
  }
  export const step = (by: number) => here()?.step(by)
  export const edge = (last: boolean) => here()?.edge(last)
  /** Answers the message the keyboard is on. */
  export function reply() {
    if (thread && !transcript?.on()) { write(); return }
    const message = transcript?.on(), m = store.messages.get(chat.id)?.find(m => m.id === message)
    if (!m || m.pos === undefined || !isTalk(m)) return
    store.replyTo(m)
    came = { chat: chat.id, message: m.id, asked: store.asked }
  }
  /** Ctrl R, from anywhere: the newest thread or message, then the one before it each time. */
  export function previous() {
    if (!isActive(chat)) return
    const all = [...new Set((store.messages.get(chat.id) ?? []).filter(m => isTalk(m) && m.pos !== undefined).map(threadOf).reverse())]
    const next = all[all.indexOf(thread ?? '') + 1]
    if (next) store.openThread(next)
  }
  /** The message the keyboard is on, in the chat or in its thread. */
  function focused(): Omit<Asked, 'on'> | undefined {
    const inThread = talkOf?.on(), id = inThread ?? transcript?.on(), of = inThread ? thread : undefined
    const message = store.messages.get(placeOf(chat.id, of))?.find(m => m.id === id && isTalk(m))
    return message && { chat, message, thread: of }
  }
  export function react() { const a = focused(); if (a && canReact(chat, a.message)) reactions.ask(a.message, a.thread) }
  /** Under the name, where the message begins. Says whether the keyboard was on a message. */
  export function menu() {
    const on = document.activeElement, a = focused(), r = on?.closest('article')?.querySelector('.body')?.getBoundingClientRect()
    if (a && r) showChoices({ ...a, on: on! }, r.left, Math.max(r.top, 0) + 24)
    return !!a
  }
  const over = (el: Element) => phone ? slides(el) : { duration: 0 }
</script>

<svelte:window onresize={onlyThis} />

<section class={{ beside, informed: informed && !narrow, covered: hidden }} style:--want={store.threadWidth ? store.threadWidth + 'px' : undefined} aria-label={chat.title} data-takes={isActive(chat) ? chat.id : undefined} data-file-drop-target>
  {#if files.over === chat.id}<div class="drop"></div>{/if}
  <header inert={under}>
    <button class="back round" onclick={() => (store.listing = true)} aria-label="Chats" title="Chats"><Glyph name="back" />{#if store.unread}<i></i>{/if}</button>
    <h1><button class="title" onmousedown={e => e.preventDefault()} onclick={e => home ? info.toggleGroup(home.id, !e.detail) : info.toggle(!e.detail)} aria-expanded={informed && info.showsGroup === !!home} title={home ? `People and chats in ${home.title}` : isActive(chat) && !chat.direct ? 'Name this chat in Chat Info' : 'Chat Info'}>
      {#if home}<Tile group={home} size={phone ? 32 : 26} />{/if}
      <span class="title-text"><span class="line">{only ? home!.title : chat.title}</span>{#if group && !only}<span class="gtitle line">{group.title}</span>{:else if home && phone}<span class="gtitle line">{countLine(home.members)}</span>{/if}</span>
      {#if isActive(chat) && chat.automatic_title && !chat.direct}<Glyph name="pencil" size={14} />{/if}
    </button></h1>
    {#if !phone}<HeaderFaces {chat} />{/if}
    {#if isActive(chat)}<button class="round" onmousedown={e => e.preventDefault()} onclick={() => store.addTo(chat)} aria-haspopup="dialog" aria-label="Add People" title="Add People"><Glyph name="invite" /></button>
    {:else if isOpenChat(chat)}<button class="act first join-open" onclick={() => void store.joinOpen()}>Join</button>{/if}
    <button class={['round', { on: informed && !info.showsGroup }]} onmousedown={e => e.preventDefault()} onclick={e => info.toggle(!e.detail)} aria-expanded={informed && !info.showsGroup} aria-label="Chat Info" title="Chat Info"><Glyph name="info" /></button>
  </header>
  <div class="talk" inert={under}>
    {#each built as c (c.id)}<Transcript bind:this={transcripts[c.id]} chat={c} composer={c.id === id && !covered ? composer : undefined} shown={c.id === id && !alone && !hidden} beside={!narrow && (informed || !!store.threads[c.id])} {write} />{/each}
    {#key id}<JustYou {chat} />{/key}
  </div>
  {#if canWrite(chat)}<div class="holds" inert={under}><Composer bind:this={composer} {chat} up={() => transcript?.step(0)} turn={by => transcript?.turn(by)} out={() => thread ? store.closeThread() : informed ? info.close() : transcript?.step(0)} /></div>
  {:else}{#key id}<Ended {chat} />{/key}{/if}
  {#if phone ? thread : built.some(c => store.threads[c.id])}
    <aside transition:over class={{ narrow, off: !thread }} aria-label="Thread" data-takes={thread && isActive(chat) ? placeOf(chat.id, thread) : undefined} data-file-drop-target>
      {#if thread && files.over === placeOf(chat.id, thread)}<div class="drop"></div>{/if}
      {#if beside}<ThreadEdge moving={onlyThis} />{/if}
      <div class="panel">
        <header>
          {#if narrow}<button class="round" bind:this={close} onclick={() => store.closeThread()} aria-label="Back to Chat" title="Back to Chat"><Glyph name="back" /></button>{/if}
          {#if phone}<h1 class="title-text"><span class="line">Thread</span><span class="gtitle line">{chat.title}</span></h1>{:else}<h1 class="line">Thread</h1>{/if}
          {#if !narrow}<button class="round" bind:this={close} onclick={() => store.closeThread()} aria-label="Close Thread" title="Close Thread"><Glyph name="close" size={16} /></button>{/if}
        </header>
        <div class="talk">
          {#each built.filter(c => store.threads[c.id] && (!phone || c.id === id)) as c (placeOf(c.id, store.threads[c.id]))}<Transcript bind:this={transcripts[placeOf(c.id, store.threads[c.id])]} chat={c} thread={store.threads[c.id]} shown={c.id === id} {write} />{/each}
        </div>
        {#if thread && isActive(chat)}{#key thread}<Composer bind:this={replying} {chat} {thread} up={() => talkOf?.step(0)} turn={by => talkOf?.turn(by)} out={() => store.closeThread()} />{/key}{/if}
      </div>
    </aside>
  {/if}
  {#if informed}<Side bind:this={about} {chat} {narrow} done={dismiss} />{/if}
</section>

<style>
  .holds { display: contents; }
  section { flex: 1; min-width: 0; height: 100%; display: flex; flex-direction: column; background: var(--page); position: relative; }
  /* From 288 to 640, with at least 320 for the chat. Half each where there's little room. */
  section { --thread: clamp(min(288px, 50%), var(--want, min(420px, 50%)), min(640px, 100% - min(320px, 50%))); }
  .beside > header { right: calc(var(--thread) + 14px); }
  .informed { --thread: 300px; }
  .beside > :global(footer), .beside > .holds > :global(footer), .informed > :global(footer), .informed > .holds > :global(footer) { margin-right: var(--thread); }
  :is(.beside, .informed) > .talk > :global(.just) { right: var(--thread); }
  /* It has the color of the list on the other side, so code in it takes the color of the chat. */
  aside { --icon: 28px; --gutter: 10px; --side: 16px; position: absolute; z-index: 6; inset: 0 0 0 auto; width: var(--thread); }
  aside:not(.narrow) { --code: var(--page); } aside:not(.narrow) .panel { --page: var(--sidebar); }
  .off, .covered > header, .covered > :global(footer), .covered > .holds > :global(footer) { visibility: hidden; }
  .panel { position: relative; height: 100%; display: flex; flex-direction: column; background: var(--page); }
  aside.narrow { width: 100%; }
  header { position: absolute; z-index: 5; inset: 0 14px auto 0; height: var(--header); display: flex; align-items: center; gap: 12px; padding: 0 calc(var(--side) - 14px) 0 var(--side); pointer-events: none; }
  header > * { pointer-events: auto; }
  h1 { flex: 1; min-width: 0; font-size: var(--t-title); font-weight: 600; }
  h1:has(button) { display: flex; min-width: min(128px, 40%); pointer-events: none; }
  .title { min-width: 0; height: 36px; display: flex; align-items: center; gap: 8px; margin-left: -12px; padding: 0 12px; border-radius: var(--pill); pointer-events: auto; } .title:hover { background: var(--hover); } .title > :global(svg) { color: var(--secondary); flex: none; }
  .title-text { min-width: 0; display: flex; align-items: baseline; gap: 6px; }
  .gtitle { font-size: var(--t-second); font-weight: 400; color: var(--secondary); }
  .join-open { min-height: 36px; height: 36px; padding: 0 16px; }
  .on { color: var(--accent); }
  .back { display: none; position: relative; margin-left: -4px; }
  .back i { position: absolute; top: 1px; right: 1px; width: 9px; height: 9px; border-radius: 50%; background: var(--accent); box-shadow: 0 0 0 2px var(--page); }
  .talk { position: relative; flex: 1; min-height: 0; }
  /* Where files will go when they're let go of. */
  .drop { position: absolute; z-index: 8; inset: 4px; pointer-events: none; border: 2px solid var(--accent); border-radius: var(--panel); background: color-mix(in srgb, var(--accent), transparent 90%); animation: over var(--quick) ease-out; }
  .beside > .drop { right: calc(var(--thread) + 4px); } aside > .drop { border-radius: calc(16px * var(--round)); }
  @keyframes over { from { opacity: 0; } }
  :global(.phone) {
    .back { display: none; } header { inset-inline-end: 0; gap: 0; padding: var(--safe-top) 4px 0; } header::before { content: ''; width: calc(var(--side) - 4px); }
    .title { height: 48px; margin: 0; padding: 0 8px 0 0; } .title-text { flex-direction: column; align-items: flex-start; gap: 0; line-height: 1.25; } .title-text > :global(*) { max-width: 100%; }
    .round { background: none; } .back i { top: 12px; right: 8px; width: 10px; height: 10px; } .join-open { height: 48px; min-height: 48px; margin: 0 4px; }
    aside { --icon: 32px; } aside header h1 { padding-left: 4px; }
    .panel > .talk { flex: 1; }
  }
  :global(.phone.one) .back { display: grid; } :global(.phone.one) header::before, :global(.phone) aside header::before { display: none; }
  @media (max-width: 640px) { .back { display: grid; } }
</style>
