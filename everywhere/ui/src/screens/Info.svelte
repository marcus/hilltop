<script lang="ts">
  import { tick } from 'svelte'
  import { absence, audience, grouped, hasAgents, isActive, isMe, me, others, terms, until } from '../lib/chats'
  import { countLine, isGeneral, isListed, isWholeGroup, removalFrom } from '../lib/groups'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { info, savedTitle } from '../lib/info.svelte'
  import { onlyOnce } from '../lib/press'
  import { shared } from '../lib/shared.svelte'
  import { store, type Item } from '../lib/store.svelte'
  import type { Chat, Member, Open } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import IconPicker from './IconPicker.svelte'
  import MemberRow from './MemberRow.svelte'
  import NameField from './NameField.svelte'
  import Shared from './Shared.svelte'
  import SharedRow from './SharedRow.svelte'

  /** Who is in a chat, what was shared, what you're told about, and leaving it. What belongs to its group is on the group's page. */
  let { chat, narrow, done, focus }: { chat: Chat; narrow: boolean; done: () => void; focus: () => void } = $props()
  const group = $derived(store.groupOf(chat)), active = $derived(isActive(chat)), general = $derived(isGeneral(chat, group))
  const links = $derived(active && !group ? info.links.get(chat.id) ?? [] : [])
  const now = $derived(info.attention.get(chat.id))
  $effect(() => { void chat.changed; if (active) void info.refresh(chat.id) })
  let choosing = $state<HTMLElement>()
  $effect(() => { void chat.id; choosing = undefined })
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
</script>

{#if info.shared}
  <header class="over">
    <button class="tool" onclick={() => info.back()} aria-label="Back to Chat Info" title="Back to Chat Info"><Glyph name="back" size={16} /></button>
    <h2 class="head">{shared.title(chat.id)}</h2>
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
  <div class="people">
    {#if whole && group}
      <h3 class="head">Everyone in {group.title}</h3>
      <div class="everyone">
        {#each grouped(chat).flat() as m (idOf(m))}
          {const f = $derived(faceOf(chat, m))}
          <img src={picture(f.icon, f.kind, f.photo, store.dark)} alt={m.label} title={m.label} />
        {/each}
      </div>
      {#each chat.members.filter(m => !!absence(m)) as m (idOf(m))}
        <MemberRow room={chat} member={m} items={about(m)} />
      {/each}
    {:else}
      <h3 class="head">{chat.members.length === 1 ? '1 member' : `${chat.members.length} members`}</h3>
      {#each grouped(chat) as [lead, ...agents] (idOf(lead!))}
        <div class="group">
          <MemberRow room={chat} member={lead!} items={about(lead!)} icon={isMe(lead!) && active && !group ? from => (choosing = from) : undefined} />
          {#if agents.length}<div class="agents">{#each agents as a (idOf(a))}<MemberRow room={chat} member={a} nested items={about(a)} />{/each}</div>{/if}
        </div>
      {/each}
    {/if}
    {#if links.length}
      <h3 class="head">Open invitations</h3>
      {#each links as l (l.id)}
        <div class="open"><p><b>{audience(l)}</b><span>{terms(l, store.now)}</span></p>{#if l.mine}<button class="revoke" onclick={e => revoke(e, l)} aria-label="Revoke Invitation">Revoke</button>{/if}</div>
      {/each}
    {/if}
  </div>
  {#if active || shared.kinds(chat.id).length}
    <div class="choices">
      <SharedRow {chat} open={kind => { onlyOnce(); info.shared = kind }} />
      {#if active}
        {#if store.problem && narrow}<p class="problem" role="alert">{store.problem}</p>{/if}
        {#if hasAgents(chat)}
          <button class="choice" role="switch" aria-checked={chat.agents_paused === true} onclick={() => void store.pause(chat.id, !chat.agents_paused)}><Glyph name="pause" /><b>Agents Wait for Their Name</b><i class={['switch', { on: chat.agents_paused }]}></i></button>
        {/if}
        {#if now}
          <button class="choice" onclick={notifications} aria-haspopup="menu" aria-label="Notifications: {told}"><Glyph name={snoozed || now.mode === 'nothing' ? 'bellOff' : 'bell'} /><p><b>Notifications</b><span>{told}</span></p><i><Glyph name="either" size={14} /></i></button>
        {/if}
        {#if !general}
          <button class="leave" onclick={() => { onlyOnce(); void info.leave(chat) }}><Glyph name="leave" size={16} />Leave Chat</button>
        {/if}
      {/if}
    </div>
  {/if}
{/if}
{#if choosing}{const mine = $derived(me(chat)!)}<IconPicker anchor={choosing} current={mine.picture === undefined ? faceOf(chat, mine).icon : ''} taken={others(chat).map(m => m.icon)} choose={name => void store.wearIcon(chat.id, name)} use={path => store.wearPicture(chat.id, path)} close={() => (choosing = undefined)} />{/if}

<style>
  header { flex: none; display: flex; align-items: flex-start; gap: 6px; padding: 16px 12px 0 20px; }
  header.back { padding-left: 12px; gap: 4px; }
  .over { gap: 2px; padding-left: 12px; margin-bottom: 12px; }
  h2 { flex: 1; min-width: 0; min-height: 28px; padding: 3px 0; font-size: var(--t-title); font-weight: 600; line-height: 1.35; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; overflow-wrap: anywhere; }
  .glink { flex: none; display: inline-flex; align-items: center; gap: 4px; width: fit-content; max-width: calc(100% - 40px); margin: 2px 20px 0; font-size: var(--t-second); font-weight: 500; color: var(--accent); text-align: left; }
  .glink:hover { text-decoration: underline; text-underline-offset: 2px; }
  h2.head { font-size: var(--t-second); padding-top: 6px; }
  .people { flex: 1 0 auto; height: 0; min-height: 132px; overflow-y: auto; display: flex; flex-direction: column; gap: 14px; padding: 12px 12px 14px 20px; }
  /* What goes under the choices fades out, and isn't cut. */
  .people::before, .people::after { content: ''; position: sticky; z-index: 1; flex: none; height: 12px; pointer-events: none; }
  .people::before { top: -12px; margin: -12px 0 -14px; background: linear-gradient(var(--panel-color), transparent); } .people::after { bottom: -14px; margin: -14px 0 -14px; height: 14px; background: linear-gradient(transparent, var(--panel-color)); }
  .head + .group, .head + .open, .head + .everyone { margin-top: -4px; }
  .everyone { display: flex; flex-wrap: wrap; gap: 6px; padding-right: 8px; }
  .everyone img { width: 28px; height: 28px; flex: none; }
  .choice p { flex: 1; min-width: 0; display: grid; gap: 2px; } b { font-weight: 500; } .choice p span { font-size: var(--t-second); color: var(--secondary); }
  .open + :global(.open) { margin-top: -6px; }
  .choices { flex: none; display: grid; gap: 2px; padding: 6px 12px 14px; }
  .choice { display: flex; align-items: center; gap: 12px; min-height: 34px; padding: 4px 8px; } .choice:hover { background: var(--hover); } .choice > b { flex: 1; } .choice > i { flex: none; color: var(--secondary); }
  .choice > :global(svg) { margin-left: 2px; }
  .switch { position: relative; width: 32px; height: 18px; border-radius: var(--pill); background: var(--outline); transition: background var(--quick); }
  .switch::after { content: ''; position: absolute; inset: 2px auto 2px 2px; width: 14px; border-radius: inherit; background: var(--page); transition: translate var(--quick); }
  .switch.on { background: var(--accent); } .switch.on::after { translate: 14px 0; }
  .leave { margin: 6px 8px 0; }
  /* All of it scrolls, and nothing in it scrolls by itself. */
  :global(.phone) {
    header { align-items: center; padding: 8px 4px 0 var(--side); } header.back, .over { padding-left: 4px; } .over { margin-bottom: 0; }
    h2, h2.head { padding: 0; margin: 6px 0; min-height: 0; } h2.head { font-size: var(--t-title); color: inherit; }
    .glink { min-height: 48px; margin: -8px var(--side) 0; }
    .people { height: auto; flex: none; min-height: 0; overflow: visible; gap: 12px; padding: 12px var(--side) 16px; } .people::before, .people::after { display: none; }
    .head { margin-top: 4px; } .head + .group, .head + .open, .head + .everyone { margin-top: 0; }
    .everyone { gap: 8px; } .everyone img { width: 36px; height: 36px; }
    .choices { padding: 0 calc(var(--side) - 8px) 12px; } .choice { min-height: 52px; padding: 6px 8px; gap: 16px; }
    .leave { margin-top: 12px; }
    .switch { width: 46px; height: 28px; } .switch::after { inset: 3px auto 3px 3px; width: 22px; } .switch.on::after { translate: 18px 0; }
  }
  .problem { padding: 0 8px 4px; }
</style>
