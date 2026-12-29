<script lang="ts">
  import { isMe } from '../lib/chats'
  import { canStartIn, groupRoom, isNewChatOpen, isNewChatReady, isStranded, onlyWith, orderedGroups, peopleFirst } from '../lib/groups'
  import { store } from '../lib/store.svelte'
  import type { Member } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import Panel from './Panel.svelte'
  import PeoplePicker from './PeoplePicker.svelte'

  /** A new chat in a group, or Add a Chat on a chat by itself. Opens like a new message. */
  let { place }: { place: string } = $props()
  const group = $derived(store.group(place)), chat = $derived(store.chat(place))
  const room = $derived(group ? groupRoom(group) : chat)
  const everyone = $derived(store.everyoneIn(place))
  const others = $derived(peopleFirst(everyone.filter(m => !isMe(m))))
  const draft = $derived(store.newChat(place))
  const isOpen = $derived(isNewChatOpen(draft, everyone))
  const needsGroup = $derived(store.needsGroupName(place))
  const ready = $derived(isNewChatReady(draft, everyone, needsGroup) && !store.isStarting)
  const heading = $derived(group ? 'New Chat' : 'Add a Chat')
  const name = $derived(needsGroup ? (draft.group.trim() || 'the group') : room?.title ?? '')
  const activeGroups = $derived(orderedGroups(store.groups).filter(canStartIn))

  const update = (patch: Partial<typeof draft>) => store.setNewChat(place, { ...draft, ...patch })
  const close = () => { store.startingIn = undefined; store.wrong('') }
  const start = () => { if (ready) void store.startChatIn(place) }
  const refusal = (m: Member) => !isOpen && isStranded(everyone, m, draft.people) ? onlyWith(m) : undefined

  let nameField = $state<HTMLInputElement>()
  $effect(() => { void place; nameField?.focus({ preventScroll: true }) })

  function chooseWhere(e: MouseEvent) {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect()
    store.menu = {
      x: r.left, y: r.bottom + 4,
      items: [
        ...activeGroups.map(g => ({ name: g.title, on: g.id === place, go: () => store.beginStartingIn(g.id) })),
        { name: 'With New People', line: true, go: () => store.startApart() },
      ],
    }
  }
</script>

<Panel title={heading} outside={true} compact onclose={close}>
  <div class="body">
    <div class="form-line">
      <span class="label" aria-hidden="true">In</span>
      {#if group}
        <button type="button" class="where" onclick={chooseWhere} aria-haspopup="menu" aria-label="In: {name}"><span class="line">{name}</span><Glyph name="either" size={13} /></button>
      {:else if needsGroup}
        <input value={draft.group} oninput={e => update({ group: e.currentTarget.value })} placeholder="Group name" aria-label="Group name" spellcheck="false" autocomplete="off" />
      {:else}
        <span class="plain line">{name}</span>
      {/if}
    </div>
    <div class="form-line">
      <span class="label" aria-hidden="true">Name</span>
      <input bind:this={nameField} value={draft.title} oninput={e => update({ title: e.currentTarget.value })} onkeydown={e => { if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); start() } }} placeholder={isOpen ? '' : 'Optional'} aria-label="Chat name" spellcheck="false" autocomplete="off" />
    </div>
    {#if room}
      <PeoplePicker
        people={others} {room} picked={draft.people}
        placeholder={!isOpen ? (draft.people.length ? '' : 'Who is it for?') : (draft.people.length ? `and anyone in ${name}` : `Anyone in ${name}`)}
        {refusal} rows={5}
        onpick={people => update({ people })} onsubmit={start}
      />
    {/if}
    {#if store.problem}<p class="problem" role="alert">{store.problem}</p>{/if}
    <footer>
      <div class="segmented" role="radiogroup" aria-label="Who can find it">
        <button type="button" role="radio" aria-checked={isOpen} class={{ on: isOpen }} onclick={() => update({ chosen: true })}>Open</button>
        <button type="button" role="radio" aria-checked={!isOpen} class={{ on: !isOpen }} onclick={() => update({ chosen: false })}>Unlisted</button>
      </div>
      <button type="button" class="act first" disabled={!ready} onclick={start}>Start Chat</button>
    </footer>
  </div>
</Panel>

<style>
  .body { margin-top: -6px; }
  .form-line { display: flex; align-items: center; gap: 8px; min-height: 42px; padding: 8px 0; border-bottom: 1px solid var(--divider); }
  .label { flex: none; color: var(--secondary); }
  .where { display: inline-flex; align-items: center; gap: 5px; min-height: 26px; font-weight: 500; color: var(--ink); max-width: 100%; }
  .where > :global(svg) { color: var(--secondary); }
  .plain { color: var(--ink); }
  input { flex: 1; min-width: 0; height: 26px; color: var(--ink); user-select: text; -webkit-user-select: text; }
  .problem { margin-top: 12px; font-size: var(--t-second); color: var(--alert); }
  footer { display: flex; align-items: center; justify-content: space-between; gap: 12px; margin-top: 16px; }
  .segmented { display: inline-flex; padding: 2px; border-radius: var(--item); background: var(--control); }
  .segmented button { min-height: 26px; padding: 0 12px; border-radius: calc(6px * var(--round)); font-weight: 500; color: var(--secondary); }
  .segmented button.on { background: var(--page); color: var(--ink); box-shadow: 0 1px 2px rgb(0 0 0 / 0.12); }
  :global(.phone) .form-line { min-height: 56px; padding: 4px 0; } :global(.phone) :is(input, .where) { height: 48px; } :global(.phone) footer { flex-wrap: wrap; } :global(.phone) .segmented { padding: 3px; border-radius: var(--pill); } :global(.phone) .segmented button { min-height: 44px; padding: 0 18px; border-radius: var(--pill); }
</style>