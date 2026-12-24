<script lang="ts">
  import { onDestroy } from 'svelte'
  import { grouped, isActive, isTalk, me, others } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Composer from './Composer.svelte'
  import Glyph from './Glyph.svelte'
  import Transcript from './Transcript.svelte'

  let { chat }: { chat: Chat } = $props()
  const transcripts = $state<Record<string, Transcript | undefined>>({}), transcript = $derived(transcripts[chat.id])
  let composer = $state<Composer>()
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
  export const write = () => composer?.focus()
  export const step = (by: number) => transcript?.step(by)
  export const edge = (last: boolean) => transcript?.edge(last)
  export const toEnd = () => transcript?.toEnd()
</script>

<svelte:window onresize={onlyThis} />

<section aria-label={chat.title}>
  <header>
    <button class="back round" onclick={() => (store.listing = true)} aria-label="Chats" title="Chats"><Glyph name="back" />{#if store.unread}<i></i>{/if}</button>
    <h1 class="line">{chat.title}</h1>
    <div class="faces" aria-label="{chat.members.length} members">
      {#each groups as g (idOf(g[0]!))}<span>{#each g as m, i (idOf(m))}{const f = $derived(faceOf(chat, m))}<img class={{ agent: i > 0 }} src={picture(f.icon, f.kind)} alt={m.label} title={m.label} decoding="sync" />{/each}</span>{/each}
    </div>
  </header>
  <div class="talk">
    {#each built as c (c.id)}<Transcript bind:this={transcripts[c.id]} chat={c} shown={c.id === id && !alone} {write} />{/each}
    {#if alone}
    {const mine = $derived(me(chat))}
    <div class="alone">{#if mine}{const f = $derived(faceOf(chat, mine))}<img src={picture(f.icon, f.kind)} alt="" />{/if}<h2>It’s just you here</h2></div>
    {/if}
  </div>
  {#if isActive(chat)}<Composer bind:this={composer} {chat} leave={() => transcript?.step(0)} />
  {:else}<p class="ended">{chat.note ?? 'You’re no longer in this chat.'}</p>{/if}
</section>

<style>
  section { flex: 1; min-width: 0; height: 100%; display: flex; flex-direction: column; background: var(--page); position: relative; }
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
  .ended { padding: 14px var(--side); color: var(--secondary); }
  @media (max-width: 640px) { .back { display: grid; } }
  @media (max-width: 420px) { .faces { display: none; } }
</style>
