<script lang="ts">
  import { untrack } from 'svelte'
  import { fade } from 'svelte/transition'
  import { isActive, isTalk, me, others } from '../lib/chats'
  import { aloneHeading } from '../lib/groups'
  import { faceOf } from '../lib/icons'
  import { quick, slide, still } from '../lib/motion'
  import { isEmpty, people } from '../lib/people.svelte'
  import { stays } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Add from './Add.svelte'
  import Bird from './Bird.svelte'

  /** A chat nobody else has joined yet. When someone does, their bird comes to yours, and both make way. */
  let { chat }: { chat: Chat } = $props()
  const empty = $derived(isEmpty(chat)), said = $derived(!!store.messages.get(chat.id)?.some(isTalk))
  const mine = $derived(me(chat)), other = $derived(others(chat)[0]), size = 72
  let meeting = $state(false), buttons = $state<Record<string, HTMLElement | undefined>>({})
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
    <h2>{aloneHeading(chat, store.groupOf(chat))}</h2>
    <div class="ways">
      {#each [['invite', 'Invite Someone'], ['agent', 'Bring an Agent']] as const as [kind, name]}
        <button class={['act', { first: kind === 'invite' }]} bind:this={buttons[kind]} aria-haspopup="dialog" onclick={() => (people.adding = { chat: chat.id, kind })}>{name}</button>
      {/each}
    </div>
  </div>
  <!-- Beside it and not in it, so that it is over the title as well. -->
  {#if empty && people.adding?.chat === chat.id && people.adding.kind !== 'both' && buttons[people.adding.kind]}{#key people.adding}<Add {chat} adding={people.adding} anchor={buttons[people.adding.kind]!} />{/key}{/if}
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
