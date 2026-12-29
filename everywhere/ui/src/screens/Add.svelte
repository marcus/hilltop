<script lang="ts">
  import { onDestroy } from 'svelte'
  import { SvelteSet } from 'svelte/reactivity'
  import { hasTalked } from '../lib/chats'
  import { cannotAdd, groupRoom, isGeneral, isListed, myAgentId, stranded } from '../lib/groups'
  import { copy, problemOf } from '../lib/hilltop'
  import { idOf } from '../lib/icons'
  import { people, type Adding } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat, Member } from '../lib/types'
  import { you } from '../lib/you.svelte'
  import Glyph from './Glyph.svelte'
  import InviteByUsername from './InviteByUsername.svelte'
  import MyAgents from './MyAgents.svelte'
  import PeoplePicker from './PeoplePicker.svelte'
  import Popover from './Popover.svelte'

  /** Inviting someone, adding people from the group, and bringing an agent. */
  let { chat, adding, anchor, onclose }: { chat: Chat; adding: Adding; anchor: HTMLElement; onclose?: () => void } = $props()
  let everything = $state(false), onlyChat = $state(false), copied = $state<'link' | 'prompt'>(), working = $state(false), problem = $state('')
  let picked = $state<string[]>([])
  /** Brought just now. They stay in the list with a check, so nothing moves under the pointer. */
  const brought = new SvelteSet<string>()
  /** The server hasn't heard of the link yet, because there is no connection. */
  let waiting = $state(false)

  $effect(() => { void chat.id; void store.refreshAgents() })

  const target = $derived(adding.place ?? chat.id)
  const group = $derived(adding.place ? undefined : store.groupOf(chat))
  const missing = $derived(adding.place || adding.kind === 'agent' ? [] : store.missingFrom(chat))
  const onlyGroup = $derived(!!group && !isListed(chat, group))
  const talked = $derived(hasTalked(store.chat(target), store.messages.get(target))), kind = $derived(adding.kind)
  const close = () => { if (onclose) onclose(); else if (people.adding === adding) people.adding = undefined }
  // Another chat has its own.
  onDestroy(() => { if (!onclose && people.adding === adding) people.adding = undefined })

  /** Your agents that can come. Those in the group already are among its people and agents above. */
  const mine = $derived.by(() => {
    if (kind === 'invite') return []
    const there = kind === 'agent' ? [] : missing.filter(m => m.mine && m.kind === 'agent').map(m => m.name)
    const outside = new Set(store.agentsOutside(chat).map(myAgentId))
    return store.agents.filter(a => (outside.has(myAgentId(a)) || brought.has(myAgentId(a))) && !there.includes(a.name))
  })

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
      if (what === 'link') { const made = await people.link(target, everything, onlyChat); waiting = made.pending === true; text = made.url } else text = await people.prompt(target, onlyChat)
      if (text && await copy(text)) copied = what; else problem = 'Hilltop couldn’t copy that. Try again.'
    } catch (e) { problem = problemOf(e).message }
    working = false
  }
  function choose(e: MouseEvent) {
    const at = (e.currentTarget as HTMLElement).getBoundingClientRect(), to = (all: boolean) => { if (all !== everything) { everything = all; copied = undefined; waiting = false } }
    store.menu = { x: at.left - 28, y: at.bottom + 4, items: [{ name: 'From now on', on: !everything, go: () => to(false) }, { name: 'Everything so far', on: everything, go: () => to(true) }] }
  }
  /** A link is made for what was chosen then, so the next one is another. */
  function limit() { onlyChat = !onlyChat; copied = undefined; waiting = false; problem = '' }
  const refusal = (m: Member) => group ? cannotAdd(m, chat, group.members, picked) : undefined
  const linkPrimary = $derived(!missing.length)
  const promptPrimary = $derived(kind === 'agent' && !missing.length && !mine.length)
</script>

<!-- Once in the panel, above everything it goes for: with the invitation, or alone with an agent's prompt. Once it's on it stays, so that a link is never made for more than was chosen. -->
{#snippet only()}
  {#if chat.can_limit || onlyChat}<button class="only" role="switch" aria-checked={onlyChat} disabled={working} onclick={limit}>Can Only Chat<i class={['switch', { on: onlyChat }]}></i></button>{/if}
{/snippet}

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
        {#if mine.length}
          <MyAgents chat={chat.id} agents={mine} {brought} onbrought={id => brought.add(id)} />
          <hr />
        {/if}
        <button class={['act', { first: !missing.length && !mine.length }]} onclick={() => { close(); people.invite(group.general!, kind === 'agent' ? 'agent' : 'both') }}>
          {kind === 'agent' ? `Bring a New Agent to ${group.title}` : `Invite Someone to ${group.title}`}
        </button>
      {:else}
        {#if missing.length}<hr />{/if}
        {#if kind !== 'agent'}
          <div class="way-in">
            {#if group && !isGeneral(chat, group)}<p>For someone who isn’t in {group.title}</p>{/if}
            {#if talked}<div class="choice"><span>They’ll see</span><button onclick={choose} aria-haspopup="menu" aria-label="They’ll see: {everything ? 'Everything so far' : 'From now on'}">{everything ? 'Everything so far' : 'From now on'}<Glyph name="open" size={12} /></button></div>
            {:else if !group && !adding.place}<p>A private link that works once.</p>{/if}
            {@render only()}
            {#if you.signedIn && you.account.open_to_invitations !== undefined}<InviteByUsername chat={target} {everything} {onlyChat} />{/if}
            <button class={['act', { first: linkPrimary }]} data-first={!missing.length ? '' : undefined} aria-busy={working} onclick={() => make('link')}>{copied === 'link' ? 'Copied' : 'Copy Link'}</button>
            {#if waiting && copied !== 'prompt'}<p>This link will work once you’re back online.</p>{/if}
          </div>
        {/if}
        {#if kind === 'both'}<hr />{/if}
        {#if kind !== 'invite'}
          {#if mine.length}
            <MyAgents chat={target} agents={mine} {brought} onbrought={id => brought.add(id)} />
            <hr />
          {/if}
          <div class="way-in">
            {#if kind === 'agent'}{@render only()}{/if}
            <p>{store.offline.size && !onlyChat ? 'The prompt will work once you’re back online.' : mine.length ? 'A prompt for a new agent, on any computer.' : 'A prompt for one agent, on any computer.'}</p>
            <button class={['act', { first: promptPrimary }]} data-first={promptPrimary ? '' : undefined} aria-busy={working} onclick={() => make('prompt')}>{copied === 'prompt' ? 'Copied' : 'Copy Prompt'}</button>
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
  .only { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-height: 24px; padding: 0 4px; }
  :global(.phone) .ways { padding: 8px var(--side) 16px; } :global(.phone) :is(.choice button, .only) { min-height: 48px; } :global(.phone) .add-group { margin-top: 0; }
</style>
