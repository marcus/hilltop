<script lang="ts">
  import { tick } from 'svelte'
  import { absence, audience, compactRoster, grouped, hasAgents, isActive, isMe, me, others, terms, until } from '../lib/chats'
  import { countLine, isGeneral, isListed, isWholeGroup, removalFrom } from '../lib/groups'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { info, savedTitle } from '../lib/info.svelte'
  import { phone } from '../lib/phone'
  import { room } from '../lib/room.svelte'
  import { onlyOnce } from '../lib/press'
  import { shared } from '../lib/shared.svelte'
  import { store, type Item } from '../lib/store.svelte'
  import type { Chat, Member, Open } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import IconPicker from './IconPicker.svelte'
  import MemberRow from './MemberRow.svelte'
  import NameField from './NameField.svelte'
  import Shared from './Shared.svelte'

  /** Who is in a chat, what was shared, what you're told about, and leaving it. What belongs to its group is on the group's page. */
  let { chat, narrow, done, focus }: { chat: Chat; narrow: boolean; done: () => void; focus: () => void } = $props()
  const group = $derived(store.groupOf(chat)), active = $derived(isActive(chat)), general = $derived(isGeneral(chat, group))
  const links = $derived(active && !group ? info.links.get(chat.id) ?? [] : [])
  const now = $derived(info.attention.get(chat.id))
  $effect(() => { void chat.changed; if (active) void info.refresh(chat.id) })
  let choosing = $state<HTMLElement>(), expanded = $state(false)
  $effect(() => { void chat.id; choosing = undefined; expanded = false })
  /** Whatever had the keyboard may be gone. It never lands on the next button by itself. */
  async function after(it: Promise<unknown>) { await it; await tick(); if (!document.activeElement || document.activeElement === document.body) focus() }
  /** Under the name, and leads to the group: who can come in here. */
  const place = $derived(!group ? '' : group.alone ? countLine(group.members) : general || chat.direct ? `In ${group.title}` : isListed(chat, group) ? `Everyone in ${group.title} can join` : `Only these people, in ${group.title}`)

  function under(e: MouseEvent, items: Item[]) { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); store.menu = { x: r.right - 190, y: r.bottom + 4, items } }
  const about = (m: Member): Item[] => { const name = removalFrom(chat, m, group); return name ? [{ name, alert: true, go: () => void after(info.remove(chat, m)) }] : [] }
  // The second press of two may find another invitation there.
  const revoke = (e: MouseEvent, l: Open) => { if (e.detail < 2) void after(info.revoke(chat.id, l)) }

  const modes = [['everything', 'Everything'], ['people', 'People and Mentions'], ['threads', 'Threads and Mentions'], ['mentions', 'Mentions and Replies'], ['nothing', 'Nothing']] as const
  let clock = $state(Date.now())
  const snoozed = $derived((now?.snooze_until ?? 0) > clock ? now!.snooze_until! : undefined)
  $effect(() => { void now; clock = Date.now(); if (!snoozed) return; const t = setTimeout(() => (clock = Date.now()), Math.min(snoozed - Date.now() + 50, 2 ** 31 - 1)); return () => clearTimeout(t) })
  const told = $derived(snoozed ? `Snoozed until ${until(snoozed, clock)}` : modes.find(([m]) => m === now?.mode)?.[1] ?? 'Nothing')
  function notifications(e: MouseEvent) {
    const to = (...change: string[]) => () => void info.attend(chat.id, ...change), at = (t: Date) => to('--until=' + t.toISOString())
    // Nine in the morning, when a day usually starts.
    const tomorrow = new Date(); tomorrow.setDate(tomorrow.getDate() + 1); tomorrow.setHours(9, 0, 0, 0)
    under(e, [
      ...modes.filter(([m]) => m !== 'threads' || now?.mode === m).map(([m, name]) => ({ name, on: now?.mode === m, go: to(m) })),
      ...(snoozed ? [{ name: 'End Snooze', line: true, go: to('--unsnooze') }] : [{ name: 'Snooze for an Hour', line: true, go: at(new Date(Date.now() + 3_600_000)) }, { name: 'Snooze Until Tomorrow', go: at(tomorrow) }]),
    ])
  }
  const whole = $derived(isWholeGroup(chat, group))
  // A phone and a short window have one scroll. Allow for the controls growing with the text.
  const single = $derived(phone || room.height < 560 + 24 * store.step)
  const compact = $derived((single || whole) && chat.members.length > 6)
  const groups = $derived(grouped(chat))
  const roster = $derived(compact && !expanded ? compactRoster(groups, whole ? 6 : 4) : groups)
  const parts = $derived(shared.lists.get(chat.id)?.parts), decisions = $derived(!!parts?.decisions.items.length)
  const first = $derived(shared.kinds(chat.id)[0])
  // Return to Chat Info if the last question or shared item went away.
  $effect(() => { if (parts && info.shared && !(info.shared === 'decisions' ? decisions : first)) info.back() })
</script>

{#if info.shared}
  <header class={['over', { deciding: info.shared === 'decisions' }]}>
    <button class="tool" onclick={() => info.back()} aria-label="Back to Chat Info" title="Back to Chat Info"><Glyph name="back" size={16} /></button>
    <h2>{info.shared === 'decisions' ? 'Decisions' : shared.title(chat.id)}</h2>
    <button class="tool" onclick={done} aria-label="Close Chat Info" title="Close Chat Info"><Glyph name="close" size={16} /></button>
  </header>
  <Shared {chat} bind:kind={info.shared} />
{:else}
  <header class={{ back: info.inside }}>
    {#if info.inside}<button class="tool" onclick={() => info.back()} aria-label="Back to Group Info" title="Back to Group Info"><Glyph name="back" size={16} /></button>{/if}
    {#if chat.direct || general}<h2>{chat.title}</h2>
    {:else if active}<NameField id={chat.id} saved={savedTitle(chat)} kind="Chat" rename={title => void info.rename(chat, title)} {focus} />
    {:else}<h2 class="head">Chat Info</h2>{/if}
    <button class="tool" onclick={done} aria-label="Close Chat Info" title="Close Chat Info"><Glyph name="close" size={16} /></button>
  </header>
  {#if group}<button class="glink" onclick={() => info.go('group')}><span>{place}</span><Glyph name="forward" size={12} /></button>{/if}
  <div class={['people', { single }]}>
    {#if whole && group && chat.members.length}
      <h3 class="head">Everyone in {group.title}</h3>
      <div class="everyone">
        {#each roster.flat() as m (idOf(m))}
          {const f = $derived(faceOf(chat, m))}
          <img src={picture(f.icon, f.kind, f.photo, store.dark)} alt={m.label} title={m.label} />
        {/each}
      </div>
      {#each roster.flat().filter(m => !!absence(m)) as m (idOf(m))}
        <MemberRow room={chat} member={m} items={about(m)} />
      {/each}
    {:else if chat.members.length}
      <h3 class="head">{chat.members.length === 1 ? '1 member' : `${chat.members.length} members`}</h3>
      {#each roster as [lead, ...agents] (idOf(lead!))}
        <div class="group">
          <MemberRow room={chat} member={lead!} items={about(lead!)} icon={isMe(lead!) && active && !group ? from => (choosing = from) : undefined} />
          {#if agents.length}<div class="agents">{#each agents as a (idOf(a))}<MemberRow room={chat} member={a} nested items={about(a)} />{/each}</div>{/if}
        </div>
      {/each}
    {/if}
    {#if compact}
      <button class="link" aria-expanded={expanded} onclick={() => { onlyOnce(); expanded = !expanded }}>{expanded ? 'Show Fewer Members' : 'Show All Members'}</button>
    {/if}
    {#if links.length}
      <h3 class="head">Open invitations</h3>
      {#each links as l (l.id)}
        <div class="open"><p><b>{audience(l)}</b><span>{terms(l, store.now)}</span></p>{#if l.mine}<button class="revoke" onclick={e => revoke(e, l)} aria-label="Revoke Invitation">Revoke</button>{/if}</div>
      {/each}
    {/if}
  </div>
  {#if first || decisions}
    <div class="choices">
      <h3 class="head">Shared here</h3>
      {#if decisions}
        <button class="choice" onclick={() => { onlyOnce(); info.shared = 'decisions' }}><Glyph name="decision" /><b>Decisions</b><i><Glyph name="forward" size={14} /></i></button>
      {/if}
      {#if first}
        <button class="choice" onclick={() => { onlyOnce(); info.shared = first }}><Glyph name={first === 'links' ? 'link' : first === 'files' ? 'file' : 'photos'} /><b>{shared.title(chat.id)}</b><i><Glyph name="forward" size={14} /></i></button>
      {/if}
    </div>
  {/if}
  {#if active}
    {#if store.problem && narrow}<p class="problem" role="alert">{store.problem}</p>{/if}
    {#if now || hasAgents(chat)}
      <div class="choices">
        <h3 class="head">Settings</h3>
        {#if now}
          <button class="choice" onclick={notifications} aria-haspopup="menu" aria-label="Notifications: {told}"><Glyph name={snoozed || now.mode === 'nothing' ? 'bellOff' : 'bell'} /><p><b>Notifications</b><span>{told}</span></p><i><Glyph name="either" size={14} /></i></button>
        {/if}
        {#if hasAgents(chat)}
          <button class="choice" role="switch" aria-checked={chat.agents_paused === true} onclick={() => void store.pause(chat.id, !chat.agents_paused)}><Glyph name="pause" /><b>Agents Wait for Their Name</b><i class={['switch', { on: chat.agents_paused }]}></i></button>
        {/if}
      </div>
    {/if}
    {#if !general}
      <button class="choice leave-chat" onclick={() => { onlyOnce(); void info.leave(chat) }}><Glyph name="leave" />Leave Chat</button>
    {/if}
  {/if}
{/if}
{#if choosing}{const mine = $derived(me(chat)!)}<IconPicker anchor={choosing} current={mine.picture === undefined ? faceOf(chat, mine).icon : ''} taken={others(chat).map(m => m.icon)} choose={name => void store.wearIcon(chat.id, name)} use={path => store.wearPicture(chat.id, path)} close={() => (choosing = undefined)} />{/if}

<style>
  header { flex: none; display: flex; align-items: flex-start; gap: 6px; padding: 16px 12px 0 20px; }
  header.back { padding-left: 12px; gap: 4px; }
  .over { gap: 2px; padding-left: 12px; margin-bottom: 12px; }
  h2 { flex: 1; min-width: 0; min-height: 28px; padding: 3px 0; font-size: var(--t-title); font-weight: 600; line-height: 1.35; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; overflow-wrap: anywhere; }
  .deciding { margin-bottom: 0; }
  .glink { flex: none; display: inline-flex; align-items: center; gap: 4px; width: fit-content; max-width: calc(100% - 40px); margin: 2px 20px 0; font-size: var(--t-second); font-weight: 500; color: var(--accent); text-align: left; }
  .glink span, .people h3 { overflow-wrap: anywhere; }
  .glink:hover { text-decoration: underline; text-underline-offset: 2px; }
  header :global(.name h2) { flex: 0 1 auto; }
  .people:empty { display: none; }
  .people { flex: 0 1 auto; min-height: 124px; overflow-y: auto; display: flex; flex-direction: column; gap: 16px; padding: 24px 12px 12px 20px; }
  .people:not(.single) { mask-image: linear-gradient(transparent, #000 12px calc(100% - 12px), transparent); }
  .single { flex: none; min-height: 0; overflow: visible; }
  .link { align-self: flex-start; min-height: 28px; }
  .head + .group, .head + .open, .head + .everyone { margin-top: -4px; }
  .everyone { display: flex; flex-wrap: wrap; gap: 6px; padding-right: 8px; }
  .everyone img { width: 28px; height: 28px; flex: none; }
  .choice p { flex: 1; min-width: 0; display: grid; gap: 2px; } b { font-weight: 500; } .choice p span { font-size: var(--t-second); color: var(--secondary); }
  .open + :global(.open) { margin-top: -6px; }
  .choices { flex: none; display: grid; gap: 2px; padding: 16px 12px 8px; }
  .choices .head { padding: 0 8px 4px; }
  .choice { display: flex; align-items: center; gap: 12px; min-height: 36px; padding: 4px 8px; overflow-wrap: anywhere; } .choice:hover { background: var(--hover); } .choice > b { flex: 1; } .choice > i { flex: none; color: var(--secondary); }
  .choice > :global(svg) { margin-left: 2px; }
  .switch { position: relative; width: 32px; height: 18px; border-radius: var(--pill); background: var(--outline); transition: background var(--quick); }
  .switch::after { content: ''; position: absolute; inset: 2px auto 2px 2px; width: 14px; border-radius: inherit; background: var(--page); transition: translate var(--quick); }
  .switch.on { background: var(--accent); } .switch.on::after { translate: 14px 0; }
  .leave-chat { flex: none; align-self: flex-start; margin: 12px 12px 16px; font-weight: 500; color: var(--alert); }
  /* All of it scrolls, and nothing in it scrolls by itself. */
  :global(.phone) {
    header { position: sticky; top: 0; z-index: 2; background: var(--panel-color); align-items: center; padding: 8px 4px 0 var(--side); } header.back, .over { padding-left: 4px; } .over { margin-bottom: 0; }
    header::after { content: ''; position: absolute; inset: 100% 0 auto; height: 12px; background: linear-gradient(var(--panel-color), transparent); pointer-events: none; }
    h2 { padding: 0; margin: 6px 0; min-height: 0; }
    .glink { min-height: 48px; margin: 0 var(--side); }
    .people { gap: 8px; padding: 4px var(--side) 8px; } .link { min-height: 48px; }
    .head { margin-top: 4px; } .head + .group, .head + .open, .head + .everyone { margin-top: 0; }
    .everyone { gap: 8px; } .everyone img { width: 36px; height: 36px; }
    .choices { padding: 12px calc(var(--side) - 8px) 8px; } .choice { min-height: 52px; padding: 6px 8px; gap: 16px; }
    .leave-chat { margin: 12px calc(var(--side) - 8px) 4px; }
    .switch { width: 46px; height: 28px; } .switch::after { inset: 3px auto 3px 3px; width: 22px; } .switch.on::after { translate: 18px 0; }
  }
  .problem { padding: 0 var(--side) 4px; }
</style>
