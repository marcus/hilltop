<script lang="ts">
  import { isActive, isMe } from '../lib/chats'
  import { groupRoom, isNewChatReady, isStranded, onlyWith, orderedGroups, peopleFirst } from '../lib/groups'
  import { ofMembers, picksOf } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import type { ChatGroup } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import Panel from './Panel.svelte'
  import TickRows, { submits } from './TickRows.svelte'
  import Tile from './Tile.svelte'

  /** A new chat in a group, for everyone there or for a few. */
  let { group }: { group: ChatGroup } = $props()
  const draft = $derived(store.newChat(group.id)), unnamed = $derived(store.needsGroupName(group.id))
  const name = $derived(unnamed ? draft.group.trim() || 'the group' : group.title)
  const groups = $derived(orderedGroups(store.allGroups).filter(isActive))
  const rows = $derived(ofMembers(peopleFirst(group.members.filter(m => !isMe(m))), groupRoom(group), m => isStranded(group.members, m, draft.people) ? onlyWith(m) : undefined))
  const update = (patch: Partial<typeof draft>) => store.setNewChat(group.id, { ...draft, ...patch })
  const close = () => { store.startingIn = undefined; store.wrong('') }

  function choose(e: MouseEvent) {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect()
    store.menu = { x: r.left, y: r.bottom + 4, name: 'In', items: groups.map(g => ({ name: g.title, on: g.id === group.id, go: () => {
      // What was filled in comes along, but for who it was for.
      if (g.id !== group.id && draft.title && !store.newChat(g.id).title) store.setNewChat(g.id, { ...store.newChat(g.id), title: draft.title })
      store.beginStartingIn(g.id)
    } })) }
  }
  const put = (el: HTMLElement) => el.focus({ preventScroll: true })
</script>

{#snippet kind(picks: boolean, title: string, about: string)}
  {const on = $derived(!!draft.picks === picks)}
  <button type="button" class="kind" role="radio" aria-checked={on} onkeydown={submits} onclick={() => update({ picks: picks || undefined })}>
    <span class="mark"><Glyph name={picks ? 'lock' : 'hash'} size={picks ? 16 : 17} /></span><span class="says"><b>{title}</b><small>{about}</small></span><i class={{ on }}>{#if on}<Glyph name="check" size={12} />{/if}</i>
  </button>
{/snippet}

<Panel title="New Chat" outside={true} compact onclose={close}>
  <form onsubmit={e => { e.preventDefault(); void store.startChatIn(group.id) }}>
    <div class="fields">
      <div class="entry">
        <span aria-hidden="true">In</span><Tile group={unnamed && draft.group.trim() ? { id: group.id, title: draft.group } : group} size={22} />
        {#if unnamed}<input value={draft.group} oninput={e => update({ group: e.currentTarget.value })} placeholder="Group name" aria-label="Group name" spellcheck="false" autocomplete="off" />
        {:else if groups.length > 1}<button type="button" class="where" onclick={choose} aria-haspopup="menu" aria-label="In: {name}"><span class="line">{name}</span><Glyph name="either" size={13} /></button>
        {:else}<b class="line">{name}</b>{/if}
        {#if unnamed && groups.length > 1}<button type="button" class="where other" onclick={choose} aria-haspopup="menu" aria-label="Another Group" title="Another Group"><Glyph name="either" size={13} /></button>{/if}
      </div>
      {#key group.id}<div class="entry"><label for="chat-name">Name</label><input id="chat-name" value={draft.title} oninput={e => update({ title: e.currentTarget.value })} {@attach put} spellcheck="false" autocomplete="off" /></div>{/key}
    </div>
    <div class="who" role="radiogroup" aria-label="Who’s it for?">
      <h3>Who’s it for?</h3>
      {@render kind(false, `Everyone in ${name}`, 'Anyone there can find it and join')}
      {@render kind(true, 'Only people you pick', 'Nobody else sees that it exists')}
    </div>
    {#if draft.picks}<TickRows {rows} picked={draft.people.map(id => 'm/' + id)} label="Only people you pick" onpick={all => update({ people: picksOf(all, 'm') })} />{/if}
    {#if store.problem}<p class="wrong" role="alert">{store.problem}</p>{/if}
    <div class="acts"><button class="act first" disabled={store.isStarting || !isNewChatReady(draft, unnamed)}>Start Chat</button></div>
  </form>
</Panel>

<style>
  form { gap: 14px; } .fields { gap: 0; margin-top: -6px; } .act { margin-left: auto; }
  .where { display: inline-flex; align-items: center; gap: 5px; min-height: 26px; min-width: 0; font-weight: 500; } .where > :global(svg) { color: var(--secondary); } .other { padding: 0 6px; }
  b { font-weight: 500; } .who { display: grid; grid-template-columns: minmax(0, 1fr); } h3 { padding-bottom: 4px; }
  .kind { display: flex; align-items: center; gap: 12px; min-height: 48px; margin: 0 -8px; padding: 6px 8px; } .kind:hover { background: var(--hover); } .kind:focus-visible { outline-offset: -2px; }
  .mark { width: 20px; flex: none; display: grid; place-items: center; color: var(--secondary); } .says { flex: 1; min-width: 0; display: grid; gap: 1px; overflow-wrap: anywhere; } .kind b { font-weight: 400; } small { font-size: var(--t-second); color: var(--secondary); }
  i { width: 20px; height: 20px; flex: none; display: grid; place-items: center; border-radius: 50%; box-shadow: inset 0 0 0 1.5px var(--outline); color: var(--on-button); } .on { background: var(--button); box-shadow: none; }
  :global(.phone) { .where { min-height: 48px; } .other { padding: 0 16px; } .kind { min-height: 60px; } i { width: 24px; height: 24px; } }
</style>
