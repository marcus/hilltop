<script lang="ts">
  import { onDestroy } from 'svelte'
  import { isTalk } from '../lib/chats'
  import { copy, problemOf } from '../lib/hilltop'
  import { people, type Adding } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import Popover from './Popover.svelte'

  /** Inviting someone and bringing an agent. */
  let { chat, adding, anchor }: { chat: Chat; adding: Adding; anchor: HTMLElement } = $props()
  let everything = $state(false), copied = $state<'link' | 'prompt'>(), working = $state(false), problem = $state('')
  /** The server hasn't heard of the link yet, because there is no connection. */
  let waiting = $state(false)
  const talked = $derived(!!store.messages.get(chat.id)?.some(isTalk)), kind = $derived(adding.kind)
  const close = () => { if (people.adding === adding) people.adding = undefined }
  // Another chat has its own.
  onDestroy(close)

  async function make(what: 'link' | 'prompt') {
    if (working) return
    working = true; problem = ''
    try {
      let text: string | undefined
      if (what === 'link') { const made = await people.link(chat.id, everything); waiting = made.pending === true; text = made.url } else text = await people.prompt(chat.id)
      if (text && await copy(text)) copied = what; else problem = 'Hilltop couldn’t copy that. Try again.'
    } catch (e) { problem = problemOf(e).message }
    working = false
  }
  function choose(e: MouseEvent) {
    const at = (e.currentTarget as HTMLElement).getBoundingClientRect(), to = (all: boolean) => { if (all !== everything) { everything = all; copied = undefined; waiting = false } }
    store.menu = { x: at.left - 28, y: at.bottom + 4, items: [{ name: 'From now on', on: !everything, go: () => to(false) }, { name: 'Everything so far', on: everything, go: () => to(true) }] }
  }
</script>

<Popover {anchor} {close} label={kind === 'agent' ? 'Bring an Agent' : kind === 'invite' ? 'Invite Someone' : 'Invite or Bring an Agent'}>
  <div class="ways">
    {#if kind !== 'agent'}
      <div class="way-in">
        {#if talked}<div class="choice"><span>They’ll see</span><button onclick={choose} aria-haspopup="menu" aria-label="They’ll see: {everything ? 'Everything so far' : 'From now on'}">{everything ? 'Everything so far' : 'From now on'}<Glyph name="open" size={12} /></button></div>
        {:else}<p>A private link that works once.</p>{/if}
        <button class="act first" data-first aria-busy={working} onclick={() => make('link')}>{copied === 'link' ? 'Copied' : 'Copy Link'}</button>
        {#if waiting && copied !== 'prompt'}<p>This link will work once you’re back online.</p>{/if}
      </div>
    {/if}
    {#if kind === 'both'}<hr />{/if}
    {#if kind !== 'invite'}
      <div class="way-in">
        <p>{store.offline.size ? 'The prompt will work once you’re back online.' : 'A prompt for one agent, on any computer.'}</p>
        <button class={['act', { first: kind === 'agent' }]} data-first={kind === 'agent' ? '' : undefined} aria-busy={working} onclick={() => make('prompt')}>{copied === 'prompt' ? 'Copied' : 'Copy Prompt'}</button>
      </div>
    {/if}
    {#if problem}<p class="problem" role="alert">{problem}</p>{/if}
    <span class="unseen" role="status">{copied ? 'Copied' : ''}</span>
  </div>
</Popover>

<style>
  .ways, .way-in { display: grid; gap: 12px; } .ways { gap: 18px; padding: 16px; }
  p { font-size: var(--t-second); color: var(--secondary); text-align: center; text-wrap: balance; } .problem { color: var(--alert); text-align: left; }
  hr { width: 100%; height: 1px; border: 0; background: var(--divider); }
  .choice { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 0 8px; padding: 0 4px; } .choice span { color: var(--secondary); }
  .choice button { display: flex; align-items: center; gap: 5px; min-height: 24px; font-weight: 500; white-space: nowrap; }
</style>
