<script lang="ts">
  import { tick } from 'svelte'
  import day from '../from-apps/valley-day.webp'
  import night from '../from-apps/valley-night.webp'
  import { about, isActive, isMe } from '../lib/chats'
  import { groupRoom, isListed, roomsIn } from '../lib/groups'
  import { problemOf } from '../lib/hilltop'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { info } from '../lib/info.svelte'
  import { store } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'
  import Panel from './Panel.svelte'
  import Tile from './Tile.svelte'

  let { page }: { page: { room: string; member: string } } = $props()
  const chat = $derived(store.chat(page.room)), group = $derived(store.group(page.room) ?? store.groupOf(chat))
  const room = $derived(group ? groupRoom(group) : chat), first = $derived(group?.general ?? page.room)
  const m = $derived(room?.members.find(person => idOf(person) === page.member))
  const shared = $derived(group && !group.alone ? roomsIn(store.chats, group).filter(c => isActive(c) && c.members.some(o => idOf(o) === page.member)) : [])
  const draft = $derived(store.statusDrafts[first]), old = $derived(m?.status ?? '')
  let field = $state<HTMLInputElement>(), saving = $state(false), problem = $state('')
  const close = () => (store.memberPage = undefined)
  function write(text?: string) {
    if (text === undefined) delete store.statusDrafts[first]
    else store.statusDrafts[first] = text
    problem = ''
    store.keep()
  }
  async function save() {
    if (saving || draft === undefined || draft.trim() === old) return
    saving = true
    try { await store.setStatus(first, draft) } catch (e) { problem = problemOf(e).message }
    finally { saving = false }
  }
</script>

<Panel title="Profile" outside onclose={close}>
  {#if m && room}
    {const face = $derived(faceOf(room, m))}
    <div class="portrait">
      <img class="valley" src={store.dark ? night : day} alt="" />
      <img class="face" src={picture(face.icon, face.kind, face.photo, store.dark)} alt="" />
      <h2>{m.name}</h2>
      {#if m.kind === 'agent'}<p class="small">{about(m)}</p>{/if}
      {#if store.chat(page.room)?.members.find(o => idOf(o) === page.member)?.replying?.some(r => !r.pending && r.until > Date.now())}<p class="small">Replying…</p>{/if}
      {#if isMe(m) && isActive(room) && draft !== undefined}
        <form onsubmit={e => { e.preventDefault(); void save() }}>
          {#if group}<h3>Status in {group.title}</h3>{/if}
          <input bind:this={field} aria-label="Status" placeholder="Status" value={draft} disabled={saving} oninput={e => write(e.currentTarget.value)} />
          {#if problem}<p class="wrong" role="alert">{problem}</p>{/if}
          <div class="actions">
            <button type="button" class="act" disabled={saving} onclick={() => write()}>Cancel</button>
            <button class="act first" disabled={saving || draft.trim() === old}>{!draft.trim() && old ? 'Clear Status' : 'Save'}</button>
          </div>
        </form>
      {:else}
        {#if old}<p>{old}</p>{/if}
        {#if isMe(m) && isActive(room)}
          <button class="edit" onclick={async () => { write(old); await tick(); field?.focus() }}>{old ? 'Edit Status' : 'Set Status'}</button>
        {:else if m.kind === 'person' && group && isActive(room)}
          <button class="act first message" aria-label="Message {m.name}" onclick={async () => { await store.writeTo(m!, group!); if (store.problem) problem = store.problem; else info.close() }}><Glyph name="chat" size={16} />Message</button>
          {#if problem}<p class="wrong" role="alert">{problem}</p>{/if}
        {/if}
      {/if}
    </div>
    <div class="joined">
      {#if group}<Tile {group} size={40} />{/if}
      <div class="small">
        {#if group}<b>{group.title}</b>{/if}
        {#if m.joined_at}<p>Joined {new Date(m.joined_at).toLocaleDateString(undefined, { dateStyle: 'long' })}</p>{/if}
        {#if m.kind === 'person' && m.invited_by}<p>Invited by {m.invited_by}</p>{/if}
      </div>
    </div>
    {#if shared.length}
      <div>
        <h3>{isMe(m) ? 'Your chats' : 'Chats in common'}</h3>
        {#each shared as c (c.id)}
          <button class="chat" onclick={() => { info.close(); store.openFromList(c.id) }}>
            <Glyph name={isListed(c, group) ? 'chat' : 'lock'} size={16} /><span>{c.title}</span><Glyph name="forward" size={12} />
          </button>
        {/each}
      </div>
    {/if}
  {:else}<p>No longer a member</p>{/if}
</Panel>

<style>
  .portrait { display: grid; justify-items: center; gap: 8px; text-align: center; font-size: var(--t-message); overflow-wrap: anywhere; }
  .valley { width: 100%; height: 124px; object-fit: cover; border-radius: var(--row); }
  .face { margin-top: -80px; width: 120px; height: 120px; padding: 4px; border-radius: 50%; background: var(--page); }
  h2 { font-size: calc(26px * var(--chrome)); line-height: 1.2; font-weight: 600; }
  .message { display: flex; align-items: center; gap: 8px; justify-content: center; }
  .message, .edit { margin-top: 4px; min-width: 132px; min-height: 36px; }
  .edit, .chat { color: var(--accent); font-weight: 500; }
  .portrait form { width: 100%; gap: 12px; }
  input { width: 100%; padding: 10px 16px; border-radius: 100px; border: 1px solid var(--outline); background: var(--field); user-select: text; -webkit-user-select: text; }
  .actions { display: flex; gap: 16px; justify-content: center; }
  .joined, .chat { display: flex; align-items: center; gap: 12px; text-align: left; overflow-wrap: anywhere; }
  .joined b { color: var(--ink); font-size: var(--t-title); } .joined p { margin-top: 4px; }
  h3 { margin-bottom: 4px; }
  .chat { min-height: 36px; width: 100%; } .chat span { flex: 1; }
  .chat:hover span, .edit:hover { text-decoration: underline; }
  :global(.phone) :is(.chat, .message, .edit, input) { min-height: 48px; }
</style>
