<script lang="ts">
  import { untrack } from 'svelte'
  import { fade } from 'svelte/transition'
  import { isActive, isTalk, me, others } from '../lib/chats'
  import { aloneHeading, invited } from '../lib/groups'
  import { faceOf } from '../lib/icons'
  import { info } from '../lib/info.svelte'
  import { quick, slide, still } from '../lib/motion'
  import { isEmpty } from '../lib/people.svelte'
  import { stays } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Bird from './Bird.svelte'

  /** A chat nobody else has joined yet. When someone does, their bird comes to yours, and both make way. */
  let { chat }: { chat: Chat } = $props()
  const empty = $derived(isEmpty(chat)), said = $derived(!!store.messages.get(chat.id)?.some(isTalk))
  const mine = $derived(me(chat)), other = $derived(others(chat)[0]), size = 72
  let meeting = $state(false)
  /** Whoever was asked and hasn't come. A group's own chat has the invitations of the group. */
  const group = $derived(store.groupOf(chat)), place = $derived(store.isWhole(chat) ? group!.id : chat.id)
  const asked = $derived([...new Set((info.links.get(place) ?? []).flatMap(l => invited(l) ?? []))])
  $effect(() => { void chat.changed; if (empty) void info.refreshLinks(place) })
  $effect(() => {
    if (empty) { meeting = true; return }
    if (!untrack(() => meeting)) return
    // The first words end it.
    if (said || still()) { meeting = false; return }
    const t = setTimeout(() => (meeting = false), 1500)
    return () => clearTimeout(t)
  })
  const comes = (_: Element) => { const { duration, easing } = slide(); return { duration, easing, css: (t: number, u: number) => `opacity: ${t}; translate: ${u * size * 0.8}px 0` } }
</script>

{#if empty || meeting && !said && isActive(chat)}
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class={['just', { empty }]} inert={!empty} onmousedown={stays} out:fade={quick()}>
    <div class={['birds', { two: other }]}>
      {#if mine}{const f = $derived(faceOf(chat, mine))}<div class="mine"><Bird icon={f.icon} photo={f.photo} kind={f.kind} {size} greets={other && 0.75} /></div>{/if}
      <!-- Every bird is drawn looking to the right, and this one looks at yours. A photo stays as it is. -->
      {#if other}{const f = $derived(faceOf(chat, other))}<div class={['theirs', { turned: f.kind === 'person' && !f.photo }]} in:comes><Bird icon={f.icon} photo={f.photo} kind={f.kind} {size} greets={0.15} /></div>{/if}
    </div>
    <h2>{aloneHeading(chat, group, asked)}</h2>
    <div class="ways">
      <button class="act first" aria-haspopup="dialog" onclick={() => store.addTo(chat)}>Add People</button>
      <button class="act" aria-haspopup="dialog" onclick={() => store.addTo(chat, true)}>Bring an Agent</button>
    </div>
  </div>
{/if}

<style>
  .just { position: absolute; z-index: 1; inset: var(--header) 0 0; display: flex; flex-direction: column; align-items: center; justify-content: safe center; gap: 20px; padding: 0 var(--side) 20px; overflow-y: auto; }
  .birds { position: relative; flex: none; width: 72px; height: 72px; } .birds > div { position: absolute; inset: 0; transition: translate 0.24s ease-out; }
  /* Apart by a little more than one of them is wide. */
  .two .mine { translate: -58% 0; } .birds > .theirs { inset: 0 -58% 0 58%; } .turned { scale: -1 1; }
  h2 { font-size: calc(18px * var(--chrome)); font-weight: 600; text-align: center; }
  .ways { display: flex; flex-wrap: wrap; justify-content: center; gap: 12px; } .ways button { min-width: 144px; }
  /* The birds stay where they are. */
  h2, .ways { transition: opacity var(--quick) ease-out; } .just:not(.empty) :is(h2, .ways) { opacity: 0; }
</style>
