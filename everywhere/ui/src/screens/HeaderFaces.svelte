<script lang="ts">
  import { untrack } from 'svelte'
  import { grouped, isMe, whose as agentWhose } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import { still } from '../lib/motion'
  import type { Chat, Member } from '../lib/types'

  /** Up to eight faces, each person's agents beside them and smaller. */
  let { chat }: { chat: Chat } = $props()
  const groups = $derived.by(() => {
    let left = 8
    return grouped(chat).flatMap(g => { const some = g.slice(0, left); left -= some.length; return some.length ? [some] : [] })
  })

  // Someone who has just joined lands among the others and hops once.
  let known: { chat: string; ids: Set<string> } | undefined
  const lands = (id: string) => (el: HTMLElement) => untrack(() => {
    if (known?.chat !== chat.id || known.ids.has(id) || still()) return
    el.animate([{ opacity: 0, translate: '0 -10px' }, {}], { duration: 160, easing: 'ease-out' })
    el.animate([{}, { transform: 'translateY(-5px) rotate(-7deg)' }, {}], { delay: 240, duration: 480, easing: 'ease-in-out' })
  })
  $effect(() => { known = { chat: chat.id, ids: new Set([...(known?.chat === chat.id ? known.ids : []), ...chat.members.map(idOf)]) } })

  // The name shows after a moment, and then follows the pointer along the row, also across the space between two groups.
  let tip = $state.raw<{ member: Member; x: number; y: number }>(), clock = 0
  function over(member: Member, el: HTMLElement) {
    clearTimeout(clock)
    const r = el.getBoundingClientRect(), show = () => (tip = { member, x: r.left + r.width / 2, y: r.bottom + 8 })
    if (tip) show(); else clock = window.setTimeout(show, 140)
  }
  const out = () => { clearTimeout(clock); clock = window.setTimeout(() => (tip = undefined), 140) }
  $effect(() => { void chat.id; return () => { clearTimeout(clock); tip = undefined } })
  /** Inside the window, also for the last face. */
  const inside = (el: HTMLElement) => { const r = el.getBoundingClientRect(), by = Math.min(0, innerWidth - 8 - r.right); if (by) el.style.marginLeft = by + 'px' }
  const whose = (m: Member) => { const o = isMe(m) ? 'You' : agentWhose(m); return o.charAt(0).toUpperCase() + o.slice(1) }
</script>

<svelte:window onblur={() => (tip = undefined)} />
<div class="faces" role="group" aria-label="{chat.members.length} members">
  {#each groups as g (idOf(g[0]!))}<span>{#each g as m, i (idOf(m))}{const f = $derived(faceOf(chat, m))}<button aria-label="Show {m.name}’s Profile" onclick={() => { clearTimeout(clock); tip = undefined; store.memberPage = { room: chat.id, member: idOf(m) } }}><img {@attach lands(idOf(m))} class={{ agent: i > 0, shown: tip && idOf(tip.member) === idOf(m) }} src={picture(f.icon, f.kind, f.photo, store.dark)} alt={isMe(m) ? `${m.name}, you` : m.label} onpointerenter={e => over(m, e.currentTarget)} onpointerleave={out} decoding="sync" /></button>{/each}</span>{/each}
</div>
{#if tip}
  {#key tip}<div class="tip floats" style:left="{tip.x}px" style:top="{tip.y}px" {@attach inside} aria-hidden="true"><b>{tip.member.name}</b>{#if whose(tip.member)}<span>{whose(tip.member)}</span>{/if}</div>{/key}
{/if}

<style>
  /* Who doesn't fit beside the title goes to a second line, which is out of sight. The space around leaves room to hop. */
  .faces { display: flex; flex-wrap: wrap; justify-content: end; gap: 24px 10px; height: 48px; margin: -12px; padding: 12px; overflow: hidden; pointer-events: none; } .faces span { pointer-events: auto; } .faces span { display: flex; align-items: center; gap: 2px; }
  button { display: block; border-radius: 50%; }
  img { display: block; width: 24px; height: 24px; transition: scale var(--quick) ease-out; } .agent { width: 20px; height: 20px; } .shown { scale: 1.12; }
  .tip { position: fixed; z-index: 8; translate: -50% 0; width: max-content; max-width: 180px; padding: 9px 14px; display: grid; gap: 2px; text-align: center; overflow-wrap: anywhere; pointer-events: none; }
  b { font-weight: 600; } .tip span { font-size: var(--t-second); color: var(--secondary); }
  @media (max-width: 420px) { .faces { display: none; } }
</style>
