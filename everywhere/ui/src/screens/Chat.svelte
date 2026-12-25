<script lang="ts">
  import { onDestroy } from 'svelte'
  import { grouped, isActive, isTalk, me, others, placeOf, threadOf } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { files } from '../lib/files.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Composer from './Composer.svelte'
  import Glyph from './Glyph.svelte'
  import Transcript from './Transcript.svelte'

  let { chat, narrow }: { chat: Chat; narrow: boolean } = $props()
  const transcripts = $state<Record<string, Transcript | undefined>>({}), transcript = $derived(transcripts[chat.id])
  let composer = $state<Composer>(), replying = $state<Composer>(), close = $state<HTMLElement>()
  const thread = $derived(store.thread), beside = $derived(!!thread && !narrow), talkOf = $derived(thread ? transcripts[placeOf(chat.id, thread)] : undefined)
  $effect(() => store.cover(!!thread && narrow))
  const alone = $derived(isActive(chat) && !others(chat).length && !store.messages.get(chat.id)?.some(isTalk))

  // The chats someone was in and the ones next to this one stay built, so that going there is only a matter of painting.
  const id = $derived(chat.id)
  const built = $derived((store.built.includes(id) ? store.built : [...store.built, id]).flatMap(id => store.chats.find(c => c.id === id) ?? []))
  $effect(() => {
    void id; void store.built; void store.messages.size
    const next = setTimeout(() => store.buildNext(), 120)
    return () => clearTimeout(next)
  })
  // Only the one on screen follows a window that is changing its size.
  const onlyThis = () => { if (store.built.length > 1) store.built = [id] }
  onDestroy(() => (store.built = []))

  // Up to eight faces, each person's agents beside them and smaller.
  const groups = $derived.by(() => {
    let left = 8
    return grouped(chat).flatMap(g => { const some = g.slice(0, left); left -= some.length; return some.length ? [some] : [] })
  })
  // The keyboard reads the thread when it's in there, or when there is one and it's nowhere else.
  let came: { chat: string; message: string } | undefined
  const here = () => talkOf && (narrow || !transcript?.on()) ? talkOf : transcript
  /** Puts the keyboard in the message box. After a thread, back on the message it was opened from. */
  export function write() {
    if (thread) { if (isActive(chat)) replying?.focus(); else close?.focus(); return }
    const back = came
    came = undefined
    if (back?.chat === chat.id) transcript?.to(back.message); else composer?.focus()
  }
  export const step = (by: number) => here()?.step(by)
  export const edge = (last: boolean) => here()?.edge(last)
  /** Answers the message the keyboard is on. */
  export function reply() {
    if (thread && !transcript?.on()) { write(); return }
    const message = transcript?.on(), m = store.messages.get(chat.id)?.find(m => m.id === message)
    if (!m || m.pos === undefined || !isTalk(m)) return
    came = { chat: chat.id, message: m.id }
    store.openThread(threadOf(m))
  }
</script>

<svelte:window onresize={onlyThis} />

<section class={{ beside, covered: thread && narrow }} aria-label={chat.title} data-takes={isActive(chat) ? chat.id : undefined}>
  {#if files.over === chat.id}<div class="drop"></div>{/if}
  <header>
    <button class="back round" onclick={() => (store.listing = true)} aria-label="Chats" title="Chats"><Glyph name="back" />{#if store.unread}<i></i>{/if}</button>
    <h1 class="line">{chat.title}</h1>
    <div class="faces" aria-label="{chat.members.length} members">
      {#each groups as g (idOf(g[0]!))}<span>{#each g as m, i (idOf(m))}{const f = $derived(faceOf(chat, m))}<img class={{ agent: i > 0 }} src={picture(f.icon, f.kind)} alt={m.label} title={m.label} decoding="sync" />{/each}</span>{/each}
    </div>
  </header>
  <div class="talk">
    {#each built as c (c.id)}<Transcript bind:this={transcripts[c.id]} chat={c} shown={c.id === id && !alone && !(thread && narrow)} beside={!narrow && !!store.threads[c.id]} {write} />{/each}
    {#if alone}
    {const mine = $derived(me(chat))}
    <div class="alone">{#if mine}{const f = $derived(faceOf(chat, mine))}<img src={picture(f.icon, f.kind)} alt="" />{/if}<h2>It’s just you here</h2></div>
    {/if}
  </div>
  {#if isActive(chat)}<Composer bind:this={composer} {chat} up={() => transcript?.step(0)} out={() => thread ? store.closeThread() : transcript?.step(0)} />
  {:else}<p class="ended">{chat.note ?? 'You’re no longer in this chat.'}</p>{/if}
  {#if built.some(c => store.threads[c.id])}
    <aside class={{ narrow, off: !thread }} aria-label="Thread" data-takes={thread && isActive(chat) ? placeOf(chat.id, thread) : undefined}>
      {#if thread && files.over === placeOf(chat.id, thread)}<div class="drop"></div>{/if}
      <div class="panel">
        <header>
          {#if narrow}<button class="round" bind:this={close} onclick={() => store.closeThread()} aria-label="Back to Chat" title="Back to Chat"><Glyph name="back" /></button>{/if}
          <h1 class="line">Thread</h1>
          {#if !narrow}<button class="round" bind:this={close} onclick={() => store.closeThread()} aria-label="Close Thread" title="Close Thread"><Glyph name="close" size={16} /></button>{/if}
        </header>
        <div class="talk">
          {#each built.filter(c => store.threads[c.id]) as c (placeOf(c.id, store.threads[c.id]))}<Transcript bind:this={transcripts[placeOf(c.id, store.threads[c.id])]} chat={c} thread={store.threads[c.id]} shown={c.id === id} {write} />{/each}
        </div>
        {#if thread && isActive(chat)}{#key thread}<Composer bind:this={replying} {chat} {thread} up={() => talkOf?.step(0)} out={() => store.closeThread()} />{/key}{/if}
      </div>
    </aside>
  {/if}
</section>

<style>
  section { flex: 1; min-width: 0; height: 100%; display: flex; flex-direction: column; background: var(--page); position: relative; }
  /* Half each where there's little room. */
  section { --thread: min(420px, 50%); }
  .beside > header { right: calc(var(--thread) + 14px); }
  .beside > :global(footer), .beside > .ended { margin-right: var(--thread); }
  /* It has the color of the list on the other side, so code in it takes the color of the chat. */
  aside { --icon: 28px; --gutter: 10px; --side: 16px; position: absolute; z-index: 6; inset: 0 0 0 auto; width: var(--thread); }
  aside:not(.narrow) { --code: var(--page); } aside:not(.narrow) .panel { --page: var(--sidebar); }
  .off, .covered > header, .covered > :global(footer), .covered > .ended { visibility: hidden; }
  .panel { position: relative; height: 100%; display: flex; flex-direction: column; background: var(--page); }
  aside.narrow { width: 100%; }
  header { position: absolute; z-index: 5; inset: 0 14px auto 0; height: var(--header); display: flex; align-items: center; gap: 12px; padding: 0 calc(var(--side) - 14px) 0 var(--side); pointer-events: none; }
  header > * { pointer-events: auto; }
  h1 { flex: 1; font-size: var(--t-title); font-weight: 600; }
  .faces { display: flex; gap: 8px; } .faces span { display: flex; align-items: center; gap: 2px; }
  .faces img { width: 24px; height: 24px; } .faces .agent { width: 20px; height: 20px; }
  .back { display: none; position: relative; margin-left: -4px; }
  .back i { position: absolute; top: 1px; right: 1px; width: 9px; height: 9px; border-radius: 50%; background: var(--accent); box-shadow: 0 0 0 2px var(--page); }
  .talk { position: relative; flex: 1; min-height: 0; }
  .alone { height: 100%; display: grid; place-content: center; justify-items: center; gap: 20px; } .alone img { width: 72px; height: 72px; }
  h2 { font-size: calc(18px * var(--chrome)); font-weight: 600; }
  /* Where files will go when they're let go of. */
  .drop { position: absolute; z-index: 8; inset: 4px; pointer-events: none; border: 2px solid var(--accent); border-radius: var(--panel); background: color-mix(in srgb, var(--accent), transparent 90%); animation: over var(--quick) ease-out; }
  .beside > .drop { right: calc(var(--thread) + 4px); } aside > .drop { border-radius: calc(16px * var(--round)); }
  @keyframes over { from { opacity: 0; } }
  .ended { padding: 14px var(--side); color: var(--secondary); }
  @media (max-width: 640px) { .back { display: grid; } }
  @media (max-width: 420px) { .faces { display: none; } }
</style>
