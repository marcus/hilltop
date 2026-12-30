<script lang="ts">
  import { untrack } from 'svelte'
  import { closes } from '../lib/back'
  import { hasTalked, list } from '../lib/chats'
  import { cannotAdd, groupRoom, isListed, stranded } from '../lib/groups'
  import { copy, problemOf } from '../lib/hilltop'
  import { idOf } from '../lib/icons'
  import { info } from '../lib/info.svelte'
  import { cleanUsername } from '../lib/invitations'
  import { ofAgents, ofKnown, ofMembers, people, picksOf } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat, ChatGroup, Member } from '../lib/types'
  import { you } from '../lib/you.svelte'
  import Glyph from './Glyph.svelte'
  import Panel from './Panel.svelte'
  import TickRows from './TickRows.svelte'

  /** Adding people and agents, the same for a group and for one of its chats. Whoever isn't in the group yet comes into the group. `whole` is when it's for all of it, and `agents` when it's only about those. */
  let { chat, group, whole, agents }: { chat: Chat; group?: ChatGroup; whole: boolean; agents: boolean } = $props()
  let picked = $state<string[]>([]), username = $state(''), everything = $state(false), working = $state(false), problem = $state(''), copied = $state<'link' | 'prompt'>()
  /** The server hasn't heard of the link yet, because there is no connection. */
  let waiting = $state(false)
  /** Only the people who are in it see this chat, so nobody comes from outside the group. */
  const few = $derived(!!group && !whole && !isListed(chat, group))
  const missing = $derived(whole ? [] : store.missingFrom(chat)), here = $derived((group ?? chat).members)
  const rows = $derived([
    ...(group ? ofMembers(missing.filter(m => !agents || m.kind === 'agent'), groupRoom(group), m => cannotAdd(m, chat, group.members, picksOf(picked, 'm'))) : []),
    ...(few || agents ? [] : ofKnown(store.known.filter(k => !here.some(m => m.contact === k.contact)), whole || !group ? undefined : `Not in ${group.title} yet`)),
    ...ofAgents(store.agentsOutside(chat).filter(a => !missing.some(m => m.mine && m.name === a.name))),
  ])
  const byName = $derived(!few && !agents && you.signedIn && you.account.open_to_invitations !== undefined), user = $derived(byName ? cleanUsername(username) : '')
  /** A new agent needs a prompt, which has a page of its own here. */
  let prompting = $state(untrack(() => agents && !few && !rows.length))
  const prompted = untrack(() => prompting)
  $effect(() => { if (prompting && !prompted) return closes(() => (prompting = false)) })

  const names = $derived([...rows.filter(r => picked.includes(r.id)).map(r => r.name), ...(user ? ['@' + user] : [])])
  const doing = $derived(names.length > 3 ? `Add ${names.slice(0, 2).join(', ')} and ${names.length - 2} More` : names.length ? `Add ${list(names)}` : 'Add')
  // Who comes from the group into a chat for all of it reads what everyone there can.
  const sees = $derived(!prompting && hasTalked(store.chat(chat.id), store.messages.get(chat.id)) && !(!whole && !few && names.length && !user && picked.every(id => id.startsWith('m/'))))
  // A chat that nobody named has the names of those in it.
  const title = $derived(prompting ? 'Bring a New Agent' : agents ? 'Bring an Agent' : !group || chat.direct || whole && group.automatic_title ? 'Add People' : `Add People to ${whole ? group.title : chat.title}`)
  const close = () => { store.adding = undefined; store.wrong('') }

  function pick(next: string[]) {
    const gone = few && group ? stranded(group.members, picksOf(next, 'm'), chat.members).map(m => 'm/' + idOf(m)) : []
    picked = next.filter(id => !gone.includes(id)); problem = ''
  }
  async function add(e: SubmitEvent) {
    e.preventDefault()
    if (working || !names.length) return
    working = true; problem = ''
    const ids = picksOf(picked, 'm'), members: Member[] = missing.filter(m => ids.includes(idOf(m)))
    const came = await people.bring(chat.id, { members, people: picksOf(picked, 'c'), agents: picksOf(picked, 'a'), username: user }, everything)
    working = false
    if (came.problem) { problem = came.problem; picked = picked.filter(id => !came.done.includes(id.slice(2))); if (came.done.includes(user)) username = ''; if (group) void info.refreshLinks(group.id); return }
    // Whoever was asked shows there until they come. Nothing is known here any more once this is closed.
    const place = group?.id, id = chat.id
    close()
    if (came.asked) { if (place) info.openGroup(place); else { store.show(id); info.open() } }
  }
  async function make(what: 'link' | 'prompt') {
    if (working) return
    working = true; problem = ''
    try {
      let text: string | undefined
      if (what === 'link') { const made = await people.link(chat.id, everything); waiting = made.pending === true; text = made.url; void info.refreshLinks(group?.id ?? chat.id) } else text = await people.prompt(chat.id)
      if (text && await copy(text)) copied = what; else problem = 'Hilltop couldn’t copy that. Try again.'
    } catch (e) { problem = problemOf(e).message }
    working = false
  }
  function choose(e: MouseEvent) {
    const at = (e.currentTarget as HTMLElement).getBoundingClientRect(), to = (all: boolean) => { if (all !== everything) { everything = all; copied = undefined; waiting = false } }
    store.menu = { x: at.left - 28, y: at.bottom + 4, name: 'They’ll see', items: [{ name: 'From now on', on: !everything, go: () => to(false) }, { name: 'Everything so far', on: everything, go: () => to(true) }] }
  }
</script>

<Panel {title} outside={!username} compact onclose={close} back={prompting && !prompted ? () => (prompting = false) : undefined}>
  {#if prompting}
    <p class="plain">{store.offline.size ? 'The prompt will work once you’re back online.' : 'Give this prompt to an agent, on any computer.'}</p>
    {#if problem}<p class="wrong" role="alert">{problem}</p>{/if}
    <div class="acts end"><button class="act first" aria-busy={working} onclick={() => make('prompt')}>{copied === 'prompt' ? 'Copied' : 'Copy Prompt'}</button></div>
  {:else}
    <form onsubmit={add}>
      {#if rows.length}<TickRows {rows} {picked} label={title} onpick={pick} />
      {:else if few && group}<p class="plain">{agents ? 'There is no other agent to bring.' : `Everyone in ${group.title} is here.`}</p>{/if}
      {#if byName}<div class="entry"><label for="add-user">Someone else</label><input id="add-user" bind:value={username} oninput={() => (problem = '')} placeholder="Username" spellcheck="false" autocapitalize="off" autocomplete="off" /></div>{/if}
      {#if !few}<button type="button" class="more" onclick={() => { prompting = true; problem = '' }}><span>Bring a New Agent</span><Glyph name="forward" size={14} /></button>{/if}
      {#if sees && (rows.length || !few)}<div class="sees"><span>They’ll see</span><button type="button" onclick={choose} aria-haspopup="menu" aria-label="They’ll see: {everything ? 'Everything so far' : 'From now on'}">{everything ? 'Everything so far' : 'From now on'}<Glyph name="either" size={12} /></button></div>{/if}
      {#if waiting}<p class="small">This link will work once you’re back online.</p>{/if}
      {#if problem}<p class="wrong" role="alert">{problem}</p>{/if}
      <div class="acts">
        {#if few && group}<button type="button" class="act" onclick={() => store.add(group.id, agents)}>{agents ? `Bring an Agent to ${group.title}` : `Add People to ${group.title}`}</button>
        {:else if !agents}<button type="button" class={['act', { first: !rows.length && !byName }]} aria-busy={working} onclick={() => make('link')}>{copied === 'link' ? 'Copied' : 'Copy Link'}</button>{/if}
        {#if rows.length || byName}<button class="act first" disabled={working || !names.length}>{doing}</button>{/if}
      </div>
    </form>
  {/if}
  <span class="unseen" role="status">{copied ? 'Copied' : ''}</span>
</Panel>

<style>
  form { gap: 12px; } .acts .act { overflow-wrap: anywhere; flex: 0 1 auto; max-width: 100%; } .acts > .first { margin-left: auto; } .entry { margin-top: -6px; }
  .more, .sees { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-height: 32px; } .more { margin: 0 -8px; padding: 0 8px; } .more:hover { background: var(--hover); } .more > :global(svg) { color: var(--secondary); }
  .sees span { color: var(--secondary); } .sees button { display: flex; align-items: center; gap: 5px; min-height: 24px; font-weight: 500; }
  :global(.phone) { .more, .sees, .sees button { min-height: 48px; } }
</style>
