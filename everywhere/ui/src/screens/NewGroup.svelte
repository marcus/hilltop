<script lang="ts">
  import { myAgentId } from '../lib/groups'
  import { ofAgents, ofKnown, people, picksOf } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import Panel from './Panel.svelte'
  import TickRows from './TickRows.svelte'

  /** A name and who is in it. The people you know come with a press, and anyone else later with a link. */
  const draft = $derived(store.newGroup), rows = $derived([...ofKnown(store.known), ...ofAgents(store.agents)])
  const picked = $derived([...draft.people.map(id => 'c/' + id), ...draft.agents.map(id => 'a/' + id)].filter(id => rows.some(r => r.id === id)))
  const update = (patch: Partial<typeof draft>) => store.setNewGroup({ ...draft, ...patch })
  const byName = $derived(you.signedIn && you.account.open_to_invitations !== undefined)
  const close = () => { store.grouping = false; store.wrong('') }
  function start(e: SubmitEvent) {
    e.preventDefault()
    // Someone may have left meanwhile.
    update({ people: draft.people.filter(id => store.known.some(k => k.contact === id)), agents: draft.agents.filter(id => store.agents.some(a => myAgentId(a) === id)), username: byName ? draft.username : '' })
    void people.startGroup()
  }
  const put = (el: HTMLElement) => el.focus({ preventScroll: true })
</script>

<Panel title="New Group" outside={true} compact onclose={close}>
  <form onsubmit={start}>
    <div class="entry"><label for="group-name">Name</label><input id="group-name" value={draft.title} oninput={e => update({ title: e.currentTarget.value })} {@attach put} spellcheck="false" autocomplete="off" /></div>
    {#if rows.length || byName}
      <div class="who">
        <h3>Who’s in it?</h3>
        {#if rows.length}<TickRows {rows} {picked} label="Who’s in it?" onpick={all => update({ people: picksOf(all, 'c'), agents: picksOf(all, 'a') })} />{/if}
        {#if byName}<div class="entry"><label for="group-user">Someone else</label><input id="group-user" value={draft.username} oninput={e => update({ username: e.currentTarget.value })} placeholder="Username" spellcheck="false" autocapitalize="off" autocomplete="off" /></div>{/if}
      </div>
    {/if}
    <p class="small">{rows.length || byName ? 'Or start it now and send a link.' : 'Start it now and send a link.'}</p>
    {#if store.problem}<p class="wrong" role="alert">{store.problem}</p>{/if}
    <div class="acts"><button type="button" class="link" onclick={() => store.startJoining()}>Join with a Link</button><button class="act first" disabled={people.busy || !draft.title.trim()}>{people.busy ? 'Starting…' : 'Start Group'}</button></div>
  </form>
</Panel>

<style>
  form { gap: 14px; } .entry:first-child { margin-top: -6px; } .who { display: grid; grid-template-columns: minmax(0, 1fr); gap: 6px; } .acts { align-items: center; }
</style>
