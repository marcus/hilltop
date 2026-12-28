<script lang="ts">
  import { onDestroy } from 'svelte'
  import { isTalk } from '../lib/chats'
  import { cannotAdd, groupRoom, isGeneral, stranded } from '../lib/groups'
  import { copy, problemOf } from '../lib/hilltop'
  import { idOf } from '../lib/icons'
  import { people, type Adding } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat, Member } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import PeoplePicker from './PeoplePicker.svelte'
  import Popover from './Popover.svelte'

  /** Inviting someone, adding people from the group, and bringing an agent. */
  let { chat, adding, anchor, onclose }: { chat: Chat; adding: Adding; anchor: HTMLElement; onclose?: () => void } = $props()
  let everything = $state(false), copied = $state<'link' | 'prompt'>(), working = $state(false), problem = $state('')
  let picked = $state<string[]>([])
  /** The server hasn't heard of the link yet, because there is no connection. */
  let waiting = $state(false)

  const target = $derived(adding.place ?? chat.id)
  const group = $derived(adding.place ? undefined : store.groupOf(chat))
  const missing = $derived(adding.place || adding.kind === 'agent' ? [] : store.missingFrom(chat))
  const onlyGroup = $derived(!!group && !chat.listed)
  const talked = $derived(!!store.messages.get(target)?.some(isTalk)), kind = $derived(adding.kind)
  const close = () => { if (onclose) onclose(); else if (people.adding === adding) people.adding = undefined }
  // Another chat has its own.
  onDestroy(() => { if (!onclose && people.adding === adding) people.adding = undefined })

  function setPicked(next: string[]) {
    if (chat.listed || !group) { picked = next; return }
    const gone = new Set(stranded(group.members, next, chat.members).map(idOf))
    picked = next.filter(id => !gone.has(id))
  }
  async function addSelected() {
    const selected = missing.filter(m => picked.includes(idOf(m)))
    if (!selected.length || working) return
    working = true; problem = ''
    const ok = await store.addFromGroup(chat.id, selected, everything)
    working = false
    if (ok) close(); else problem = store.problem
  }
  async function make(what: 'link' | 'prompt') {
    if (working) return
    working = true; problem = ''
    try {
      let text: string | undefined
      if (what === 'link') { const made = await people.link(target, everything); waiting = made.pending === true; text = made.url } else text = await people.prompt(target)
      if (text && await copy(text)) copied = what; else problem = 'Hilltop couldn’t copy that. Try again.'
    } catch (e) { problem = problemOf(e).message }
    working = false
  }
  function choose(e: MouseEvent) {
    const at = (e.currentTarget as HTMLElement).getBoundingClientRect(), to = (all: boolean) => { if (all !== everything) { everything = all; copied = undefined; waiting = false } }
    store.menu = { x: at.left - 28, y: at.bottom + 4, items: [{ name: 'From now on', on: !everything, go: () => to(false) }, { name: 'Everything so far', on: everything, go: () => to(true) }] }
  }
  const refusal = (m: Member) => group ? cannotAdd(m, chat, group.members, picked) : undefined
  const linkPrimary = $derived((kind !== 'both' || true) && !missing.length)
</script>

<Popover {anchor} {close} label={kind === 'agent' ? 'Bring an Agent' : kind === 'invite' ? 'Invite Someone' : 'Invite or Bring an Agent'}>
  <div class="ways">
    {#if missing.length && group}
      <div class="way-in add-group">
        <PeoplePicker
          people={missing} room={groupRoom(group)} {picked} label="Add"
          placeholder={picked.length ? '' : `Someone in ${group.title}`}
          {refusal} rows={4}
          onpick={setPicked} onsubmit={() => void addSelected()}
        />
        {#if picked.length && !chat.listed && talked}
          <div class="choice"><span>They’ll see</span><button onclick={choose} aria-haspopup="menu" aria-label="They’ll see: {everything ? 'Everything so far' : 'From now on'}">{everything ? 'Everything so far' : 'From now on'}<Glyph name="either" size={12} /></button></div>
        {/if}
        {#if picked.length}
          <button class="act first" aria-busy={working} onclick={() => void addSelected()}>Add to Chat</button>
        {/if}
      </div>
    {/if}

    {#if !picked.length}
      {#if onlyGroup && group && group.general}
        {#if missing.length}<hr />{/if}
        <button class={['act', { first: !missing.length }]} onclick={() => { close(); people.invite(group.general!, kind === 'agent' ? 'agent' : 'both') }}>
          {kind === 'agent' ? `Bring a New Agent to ${group.title}` : `Invite Someone to ${group.title}`}
        </button>
      {:else}
        {#if missing.length}<hr />{/if}
        {#if kind !== 'agent'}
          <div class="way-in">
            {#if group && !isGeneral(chat, group)}<p>For someone who isn’t in {group.title}</p>{/if}
            {#if talked}<div class="choice"><span>They’ll see</span><button onclick={choose} aria-haspopup="menu" aria-label="They’ll see: {everything ? 'Everything so far' : 'From now on'}">{everything ? 'Everything so far' : 'From now on'}<Glyph name="open" size={12} /></button></div>
            {:else if !group && !adding.place}<p>A private link that works once.</p>{/if}
            <button class={['act', { first: linkPrimary }]} data-first={!missing.length ? '' : undefined} aria-busy={working} onclick={() => make('link')}>{copied === 'link' ? 'Copied' : 'Copy Link'}</button>
            {#if waiting && copied !== 'prompt'}<p>This link will work once you’re back online.</p>{/if}
          </div>
        {/if}
        {#if kind === 'both'}<hr />{/if}
        {#if kind !== 'invite'}
          <div class="way-in">
            <p>{store.offline.size ? 'The prompt will work once you’re back online.' : 'A prompt for one agent, on any computer.'}</p>
            <button class={['act', { first: kind === 'agent' && !missing.length }]} data-first={kind === 'agent' && !missing.length ? '' : undefined} aria-busy={working} onclick={() => make('prompt')}>{copied === 'prompt' ? 'Copied' : 'Copy Prompt'}</button>
          </div>
        {/if}
      {/if}
    {/if}
    {#if problem}<p class="problem" role="alert">{problem}</p>{/if}
    <span class="unseen" role="status">{copied ? 'Copied' : ''}</span>
  </div>
</Popover>

<style>
  .ways, .way-in { display: grid; gap: 12px; } .ways { gap: 18px; padding: 16px; }
  .add-group { margin-top: -8px; }
  p { font-size: var(--t-second); color: var(--secondary); text-align: center; text-wrap: balance; } .problem { color: var(--alert); text-align: left; }
  hr { width: 100%; height: 1px; border: 0; background: var(--divider); }
  .choice { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 0 8px; padding: 0 4px; } .choice span { color: var(--secondary); }
  .choice button { display: flex; align-items: center; gap: 5px; min-height: 24px; font-weight: 500; white-space: nowrap; }
</style>
