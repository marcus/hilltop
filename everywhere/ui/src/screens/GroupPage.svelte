<script lang="ts">
  import { tick } from 'svelte'
  import { audience, grouped, isActive, isMe, me, others, terms } from '../lib/chats'
  import { countLine, groupRoom, invited } from '../lib/groups'
  import { faceOf, idOf, pick, picture } from '../lib/icons'
  import { info } from '../lib/info.svelte'
  import { phone } from '../lib/phone'
  import { onlyOnce } from '../lib/press'
  import { store, type Item } from '../lib/store.svelte'
  import type { Chat, ChatGroup, Member, Open } from '../lib/types'
  import ChatRows from './ChatRows.svelte'
  import Glyph from './Glyph.svelte'
  import IconPicker from './IconPicker.svelte'
  import MemberRow from './MemberRow.svelte'
  import NameField from './NameField.svelte'
  import Tile from './Tile.svelte'

  /** Everything about a group in one place: who is in it, who is invited, its chats, and leaving. */
  let { chat, group, narrow, done, focus }: { chat: Chat; group: ChatGroup; narrow: boolean; done: () => void; focus: () => void } = $props()
  const room = $derived(groupRoom(group)), active = $derived(isActive(group)), links = $derived(active ? info.links.get(group.id) ?? [] : [])
  const asked = $derived(links.filter(l => invited(l))), other = $derived(links.filter(l => !invited(l)))
  const problem = $derived(info.problem || (narrow ? store.problem : ''))
  $effect(() => { void group.changed; if (active) { void info.refreshLinks(group.id); if (!group.alone) void store.refreshOpenChats(group.id) } })
  let choosing = $state<HTMLElement>(), changing = $state(false), button = $state<HTMLElement>(), field = $state<NameField>()
  $effect(() => { void group.id; choosing = undefined; changing = false })

  /** Where the panel covers the chat, it makes way for the one you go to. */
  const gone = () => { if (narrow) done() }
  /** Whatever had the keyboard may be gone. It never lands on the next button by itself. */
  async function after(it: Promise<unknown>) { await it; await tick(); if (!document.activeElement || document.activeElement === document.body) focus() }
  const about = (m: Member): Item[] => !active || isMe(m) ? [] : [
    ...(m.kind === 'person' ? [{ name: `Message ${m.name}`, go: () => { const g = group; gone(); void store.writeTo(m, g) } }] : []),
    ...(m.can_remove || m.mine ? [{ name: `Remove from ${group.title}`, line: true, alert: true, go: () => void after(store.removeFromGroup(group.id, m)) }] : []),
  ]
  function under(e: MouseEvent, name: string, items: Item[]) { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); store.menu = { x: r.right - 190, y: r.bottom + 4, name, items } }
  const options = (e: MouseEvent) => under(e, group.title, [...(active ? [{ name: 'Rename Group', go: () => void field?.begin() }] : []), ...info.placing(group)])
  const cancel = (l: Open) => void after(info.revoke(group.id, l))
</script>

<header>
  {#if info.inside}<button class="tool back" onclick={() => info.back()} aria-label="Back to Chat Info" title="Back to Chat Info"><Glyph name="back" size={16} /></button>{/if}
  <div class="who">
    {#if active}
      <button class="icon" bind:this={button} onclick={() => (changing = true)} aria-label="Change Group Icon" title="Change Group Icon" aria-haspopup="dialog" aria-expanded={changing}>
        <Tile {group} size={phone ? 76 : 44} /><span class={{ changing }} aria-hidden="true">Edit</span>
      </button>
    {:else}<Tile {group} size={phone ? 76 : 44} />{/if}
    <div class="titles">
      {#if active}<NameField bind:this={field} id={group.id} saved={group.automatic_title ? '' : group.title} kind="Group" pencil={false} rename={title => void store.renameGroup(group.id, title)} {focus} />{:else}<h2>{group.title}</h2>{/if}
      <small>{countLine(group.members)}</small>
    </div>
  </div>
  <div class="tools">
    <button class="tool" onclick={options} aria-haspopup="menu" aria-label="Options for {group.title}" title="Options for {group.title}"><Glyph name="more" size={16} /></button>
    <button class="tool" onclick={done} aria-label="Close Group Info" title="Close Group Info"><Glyph name="close" size={16} /></button>
  </div>
</header>
<div class="all">
  {#if problem}<p class="problem" role="alert">{problem}</p>{/if}
  {#if active}<button class="act first add" onclick={() => store.add(group.id)}>Add People</button>{/if}
  <h3 class="head">People</h3>
  <div class="people">
    {#each grouped(room) as [lead, ...agents] (idOf(lead!))}
      <div>
        <MemberRow {room} member={lead!} items={about(lead!)} icon={isMe(lead!) && active ? from => (choosing = from) : undefined} />
        {#if agents.length}<div class="agents">{#each agents as a (idOf(a))}<MemberRow {room} member={a} nested items={about(a)} />{/each}</div>{/if}
      </div>
    {/each}
    {#each asked as l (l.id)}
      {const name = $derived(invited(l)!)}
      <div class="open">
        {#if l.for_person}<img src={picture(l.for_person.icon || pick('person', l.for_person.contact, []), 'person')} alt="" />{:else}<span class="at" aria-hidden="true">@</span>{/if}
        <p><b>{name}</b><span>Invited</span></p>
        {#if l.mine}<button class="tool" onclick={e => under(e, name, [{ name: 'Cancel Invitation', alert: true, go: () => cancel(l) }])} aria-haspopup="menu" aria-label="Options for {name}" title="Options for {name}"><Glyph name="more" size={16} /></button>{/if}
      </div>
    {/each}
  </div>
  {#if other.length}
    <h3 class="head">Open invitations</h3>
    {#each other as l (l.id)}
      <div class="open"><p><b>{audience(l)}</b><span>{terms(l, store.now)}</span></p>{#if l.mine}<button class="revoke" onclick={e => { if (e.detail < 2) cancel(l) }} aria-label="Revoke Invitation">Revoke</button>{/if}</div>
    {/each}
  {/if}
  <h3 class="head">Chats{#if active}<button class="link" onclick={() => store.beginStartingIn(group.id)}>New Chat</button>{/if}</h3>
  <ChatRows {group} {gone} />
  {#if phone && !info.of && !info.inside}<button class="to" onclick={() => info.go('chat')}><Glyph name="info" /><b>Chat Info</b><span class="line">{chat.title}</span><Glyph name="forward" size={14} /></button>{/if}
  {#if active}<button class="leave" onclick={() => { onlyOnce(); store.leavingGroup = group }}><Glyph name="leave" size={16} />Leave Group</button>{/if}
</div>
{#if choosing}{const mine = $derived(me(room)!)}<IconPicker anchor={choosing} current={mine.picture === undefined ? faceOf(room, mine).icon : ''} taken={others(room).map(m => m.icon)} choose={name => void store.wearGroupIcon(group.id, name)} use={path => store.wearGroupPicture(group.id, path)} close={() => (choosing = undefined)} />{/if}
{#if changing && button}<IconPicker anchor={button} {group} choose={color => void store.setGroupColor(group.id, color)} use={path => store.setGroupPicture(group.id, path)} close={() => (changing = false)} />{/if}

<style>
  /* As on your own in Settings. */
  .icon { position: relative; flex: none; border-radius: calc(44px * 0.28 * var(--round)); overflow: hidden; } .icon:active { transform: scale(0.97); }
  .icon > span { position: absolute; inset: auto 0 0; height: 16px; line-height: 15px; text-align: center; font-size: var(--t-detail); font-weight: 500; color: #fff; background: rgb(0 0 0 / 0.6); opacity: 0; transition: opacity var(--quick); }
  .icon:hover > span, .icon:focus-visible > span, .icon > .changing { opacity: 1; }
  header { flex: none; display: flex; align-items: flex-start; gap: 4px; padding: 16px 12px 0 20px; } .back { margin: 8px 2px 0 -8px; }
  .who { flex: 1; min-width: 0; display: flex; align-items: center; gap: 12px; } .titles { flex: 1; min-width: 0; }
  h2 { font-size: var(--t-title); font-weight: 600; line-height: 1.35; overflow-wrap: anywhere; } small { display: block; font-size: var(--t-second); color: var(--secondary); } .titles :global(.name h2) { min-height: 0; padding: 0; }
  .tools { flex: none; display: flex; padding-top: 8px; }
  .all { padding: 16px 20px 16px; display: flex; flex-direction: column; gap: 14px; }
  .all > .head { display: flex; align-items: center; justify-content: space-between; gap: 8px; margin: 6px 0 -6px; } .link { font-size: var(--t-second); min-height: 24px; }
  .people { display: grid; grid-template-columns: minmax(0, 1fr); gap: 12px; margin-right: -8px; }
  .people .open { gap: 11px; } .open img, .at { width: 36px; height: 36px; flex: none; } .open img { opacity: 0.55; } .at { display: grid; place-items: center; border-radius: 50%; background: var(--control); font-weight: 600; }
  .leave { margin-top: 6px; }
  .to { display: flex; align-items: center; gap: 16px; min-height: 52px; margin: 0 -8px; padding: 6px 8px; } .to b { font-weight: 500; } .to .line { flex: 1; text-align: right; color: var(--secondary); } .to > :global(svg) { color: var(--secondary); }
  :global(.phone) {
    .icon { border-radius: calc(76px * 0.28 * var(--round)); } .icon > span { height: 22px; line-height: 20px; opacity: 1; }
    header { position: relative; padding: 20px var(--side) 0; } .tools { position: absolute; top: 4px; right: 4px; padding: 0; } .back { position: absolute; top: 4px; left: 4px; margin: 0; }
    .who { flex-direction: column; gap: 10px; text-align: center; } .titles { width: 100%; } .titles :global(h2) { font-size: calc(24px * var(--chrome)); line-height: 1.2; margin: 0; -webkit-line-clamp: 3; line-clamp: 3; }
    .all { padding: 16px var(--side) 12px; } .add { font-size: var(--t-large); } .all > .head { font-size: var(--t-control); margin: 8px 0 -8px; } .link { min-height: 48px; font-size: var(--t-control); }
    .people { gap: 8px; margin-right: 0; } .open { min-height: 48px; } .open .tool { margin: -4px -8px -4px 0; } .open img, .at { width: 40px; height: 40px; }
  }
</style>
