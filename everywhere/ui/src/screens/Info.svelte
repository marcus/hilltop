<script lang="ts">
  import { tick, untrack } from 'svelte'
  import { cubicOut } from 'svelte/easing'
  import { about, absence, audience, grouped, hasAgents, isActive, isMe, me, others, terms, until } from '../lib/chats'
  import { canAddChat, groupRoom, isGeneral, isListed, isWholeGroup, removalFrom } from '../lib/groups'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { info, savedTitle } from '../lib/info.svelte'
  import { slide } from '../lib/motion'
  import { phone } from '../lib/phone'
  import { onlyOnce, stays } from '../lib/press'
  import type { SharedKind } from '../lib/shared'
  import { shared } from '../lib/shared.svelte'
  import { closes } from '../lib/back'
  import { dims, rises, sheet } from '../lib/sheet'
  import { store, type Item } from '../lib/store.svelte'
  import type { Chat, Member, Open } from '../lib/types'
  import Add from './Add.svelte'
  import Glyph from './Glyph.svelte'
  import IconPicker from './IconPicker.svelte'
  import Shared from './Shared.svelte'
  import SharedRow from './SharedRow.svelte'

  /** Who is here, the open invitations, what you're told about, and leaving, for a chat or its group. */
  let { chat, narrow, done }: { chat: Chat; narrow: boolean; done: () => void } = $props()
  let panel = $state<HTMLElement>(), icon = $state<HTMLElement>(), inviteBtn = $state<HTMLElement>(), choosing = $state(false), inviting = $state(false)

  const group = $derived(store.groupOf(chat))
  const ofGroup = $derived(info.showsGroup ? group : undefined)
  const room = $derived(ofGroup ? groupRoom(ofGroup) : chat)
  const id = $derived(room.id), active = $derived(isActive(room))
  const kind = $derived(ofGroup ? 'Group' : 'Chat')
  // Group links live on the group's page; lone chats show theirs in Chat Info.
  const links = $derived(active && (ofGroup || !group) ? info.links.get(id) ?? [] : [])
  const now = $derived(ofGroup ? undefined : info.attention.get(chat.id))
  const changed = $derived(room.changed)
  $effect(() => { void changed; if (active) { if (ofGroup) void info.refreshLinks(ofGroup.id); else void info.refresh(chat.id) } })
  $effect(() => { void id; choosing = false; inviting = false })
  // What was shared, which takes the place of everything else here.
  let page = $state<SharedKind>()
  $effect(() => { void chat.id; page = undefined; info.showsGroup = info.showsGroup && !!store.groupOf(chat) })
  $effect(() => { void shared.refresh(chat) })
  export const focus = () => panel?.focus({ preventScroll: true })
  // The keyboard comes in when it asked for this. Over the chat there is nowhere else for it to be.
  $effect(() => { if (info.asked || narrow) untrack(() => { info.asked = false; focus() }) })
  /** Whatever had the keyboard may be gone. It never lands on the next button by itself. */
  async function after(done: Promise<unknown>) { await done; await tick(); if (!document.activeElement || document.activeElement === document.body) focus() }

  // The name. It stays a field for as long as there is something in it that isn't saved.
  let writing = $state(false), field = $state<HTMLInputElement>()
  const saved = $derived(ofGroup ? ofGroup.title : savedTitle(chat))
  const title = $derived(store.names[id] ?? saved)
  const editing = $derived(writing || store.names[id] !== undefined)
  $effect(() => { void id; writing = false })
  async function rename() { writing = true; await tick(); field?.select() }
  function typed(value: string) { if (value === saved) { delete store.names[id]; writing = true } else store.names[id] = value; store.keep() }
  function save() {
    const draft = title; writing = false
    if (ofGroup) void store.renameGroup(ofGroup.id, draft); else void info.rename(chat, draft)
    focus()
  }
  function named(e: KeyboardEvent) {
    if (e.isComposing || e.key !== 'Enter' && e.key !== 'Escape') return
    e.preventDefault(); e.stopPropagation()
    if (e.key === 'Enter') { save(); return }
    writing = false; delete store.names[id]; store.keep(); focus()
  }

  function under(e: MouseEvent, items: Item[]) { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); store.menu = { x: r.right - 190, y: r.bottom + 4, items } }
  const options = (e: MouseEvent, m: Member, name: string) => under(e, [{
    name, alert: true,
    go: () => void after(ofGroup ? store.removeFromGroup(ofGroup.id, m) : info.remove(chat, m)),
  }])
  // The second press of two may find another invitation there.
  const revoke = (e: MouseEvent, l: Open) => { if (e.detail < 2) void after(info.revoke(id, l)) }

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
  // On a phone it is a sheet, and Back goes from what is in it to where that was opened.
  $effect(() => { if (page) return closes(() => (page = undefined), 4) })
  // The page of a group opened from the list is by itself.
  const alone = $derived(!!info.of?.group)
  $effect(() => { if (ofGroup && !alone) return closes(() => (info.showsGroup = false), 4) })
  const slides = (el: Element) => { if (phone) return rises(el); const { duration } = slide(); return { duration: narrow ? 0 : duration, easing: cubicOut, css: (_: number, u: number) => `transform: translateX(${u * 100}%)` } }
  const leaves = (el: Element) => phone ? rises(el) : { duration: 0 }
  const whole = $derived(!ofGroup && isWholeGroup(chat, group))
</script>

{#snippet member(m: Member, nested: boolean)}
  {const f = $derived(faceOf(room, m))}{const remove = $derived(removalFrom(room, m, group, !!ofGroup))}
  {const canPickIcon = $derived(isMe(m) && active && (!!ofGroup || !group))}
  <div class={['member', { nested }]}>
    {#if canPickIcon}<button class="mine" bind:this={icon} onclick={() => (choosing = true)} aria-haspopup="dialog" aria-label="Change Your Icon" title="Change Your Icon"><img src={picture(f.icon, f.kind, f.photo, store.dark)} alt="" /></button>
    {:else}<img src={picture(f.icon, f.kind, f.photo, store.dark)} alt="" />{/if}
    <p><b>{m.name}</b>{#if about(m, nested)}<span aria-hidden={nested}>{about(m, nested)}</span>{#if nested}<span class="unseen">{about(m)}</span>{/if}{/if}</p>
    <!-- The icon beside your name says the same to a screen reader. -->
    {#if phone && canPickIcon}<button class="revoke change" tabindex="-1" aria-hidden="true" onclick={() => (choosing = true)}>Change Icon</button>{/if}
    {#if remove}<button class="tool" onclick={e => options(e, m, remove)} aria-haspopup="menu" aria-label="Options for {m.name}" title="Options for {m.name}"><Glyph name="more" size={16} /></button>{/if}
  </div>
{/snippet}

{#if phone}<div class="veil" transition:dims|global onclick={done} role="presentation"></div>{/if}
<!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
<aside class={{ narrow }} aria-label={ofGroup ? 'Group Info' : 'Chat Info'} tabindex="-1" bind:this={panel} in:slides|global out:leaves|global {@attach sheet(done)} onkeydown={e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); if (page) page = undefined; else if (ofGroup) info.showsGroup = false; else done() } }}>
  {#if page}
  <header class="over">
    <button class="tool" onclick={() => { page = undefined; void after(tick()) }} aria-label="Back to Chat Info" title="Back to Chat Info"><Glyph name="back" size={16} /></button>
    <h2 class="head">{shared.title(chat.id)}</h2>
    <button class="tool" onclick={done} aria-label="Close Chat Info" title="Close Chat Info"><Glyph name="close" size={16} /></button>
  </header>
  <Shared {chat} bind:kind={page} />
  {:else}
  <header class={{ back: !!ofGroup && !alone }}>
    {#if ofGroup && !alone}<button class="tool" onclick={() => { info.showsGroup = false; void after(tick()) }} aria-label="Back to Chat Info" title="Back to Chat Info"><Glyph name="back" size={16} /></button>{/if}
    {#if !ofGroup && (chat.direct || isGeneral(chat, group))}
      <h2 class="plain">{chat.title}</h2>
    {:else if active}
      <div class="name">
        {#if editing}<input bind:this={field} value={title} oninput={e => typed(e.currentTarget.value)} onkeydown={named} onblur={() => { if (!store.menu) writing = false }} placeholder="{kind} name" aria-label="{kind} name" spellcheck="false" autocomplete="off" />
        {:else}
          <!-- The button beside it does the same with the keyboard. -->
          <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions -->
          <h2 class={{ none: !title }} title={title || undefined} onclick={rename}>{title || `${kind} name`}</h2>
        {/if}
        <button class="tool" onmousedown={e => e.preventDefault()} onclick={() => editing ? save() : void rename()} aria-label={editing ? `Save ${kind} Name` : `Rename ${kind}`} title={editing ? `Save ${kind} Name` : `Rename ${kind}`}><Glyph name={editing ? 'check' : 'pencil'} size={16} /></button>
      </div>
    {:else}<h2 class="head">{kind} Info</h2>{/if}
    <button class="tool" onclick={done} aria-label="Close Chat Info" title="Close Chat Info"><Glyph name="close" size={16} /></button>
  </header>
  {#if !ofGroup && group}
    <button class="glink" onclick={() => { info.showsGroup = true; void info.refreshLinks(group.id) }}>
      <span>{chat.direct ? 'Direct chat' : isListed(chat, group) ? 'Open' : 'Unlisted'} in {group.title}</span>
      <Glyph name="forward" size={12} />
    </button>
  {/if}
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
        {@render member(m, false)}
      {/each}
    {:else}
      <h3 class="head">{room.members.length === 1 ? '1 member' : `${room.members.length} members`}</h3>
      {#each grouped(room) as [lead, ...agents] (idOf(lead!))}
        <div class="group">
          {@render member(lead!, false)}
          {#if agents.length}<div class="agents">{#each agents as a (idOf(a))}{@render member(a, true)}{/each}</div>{/if}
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
  {#if ofGroup && active}
    <div class="choices">
      {#if store.problem && narrow}<p class="problem" role="alert">{store.problem}</p>{/if}
      <button class="choice" bind:this={inviteBtn} onmousedown={stays} onclick={() => (inviting = true)} aria-haspopup="dialog"><Glyph name="invite" /><b>Invite</b></button>
      <button class="choice" onclick={() => store.beginStartingIn(ofGroup.id)}><Glyph name="compose" /><b>New Chat</b></button>
      <button class="choice" onclick={() => store.browse(ofGroup.id)}><Glyph name="hash" /><b>Browse Chats</b></button>
      <button class="leave" onclick={() => { onlyOnce(); store.leavingGroup = ofGroup }}><Glyph name="leave" size={16} />Leave Group</button>
    </div>
  {:else if !ofGroup && (active || shared.kinds(chat.id).length)}
    <div class="choices">
      <SharedRow {chat} open={kind => { onlyOnce(); page = kind; void after(tick()) }} />
      {#if active}
        {#if store.problem && narrow}<p class="problem" role="alert">{store.problem}</p>{/if}
        {#if canAddChat(chat)}
          <button class="choice" onclick={() => store.beginStartingIn(chat.id)}><Glyph name="chatPlus" /><b>Add a Chat</b></button>
        {/if}
        {#if hasAgents(chat)}
          <button class="choice" role="switch" aria-checked={chat.agents_paused === true} onclick={() => void store.pause(chat.id, !chat.agents_paused)}><Glyph name="pause" /><b>Agents Wait for Their Name</b><i class={['switch', { on: chat.agents_paused }]}></i></button>
        {/if}
        {#if now}
          <button class="choice" onclick={notifications} aria-haspopup="menu" aria-label="Notifications: {told}"><Glyph name={snoozed || now.mode === 'nothing' ? 'bellOff' : 'bell'} /><p><b>Notifications</b><span>{told}</span></p><i><Glyph name="either" size={14} /></i></button>
        {/if}
        {#if !isGeneral(chat, group)}
          <button class="leave" onclick={() => { onlyOnce(); void info.leave(chat) }}><Glyph name="leave" size={16} />Leave Chat</button>
        {/if}
      {/if}
    </div>
  {/if}
  {/if}
  {#if choosing && icon}{const mine = $derived(me(room)!)}<IconPicker anchor={icon} current={mine.picture === undefined ? faceOf(room, mine).icon : ''} taken={others(room).map(m => m.icon)} choose={name => void (ofGroup ? store.wearGroupIcon(ofGroup.id, name) : store.wearIcon(chat.id, name))} use={path => ofGroup ? store.wearGroupPicture(ofGroup.id, path) : store.wearPicture(chat.id, path)} close={() => (choosing = false)} />{/if}
  {#if inviting && inviteBtn && ofGroup}<Add chat={room} adding={{ chat: room.id, kind: 'both', place: ofGroup.general ?? ofGroup.id }} anchor={inviteBtn} onclose={() => (inviting = false)} />{/if}
</aside>

<style>
  aside { position: absolute; z-index: 6; inset: var(--header) 12px 12px auto; width: 288px; display: flex; flex-direction: column; overflow-y: auto; border-radius: var(--panel); background: var(--panel-color); outline: 0; --panel-color: var(--sidebar); }
  .narrow { inset: 0; width: auto; border-radius: 0; --panel-color: var(--page); }
  header { flex: none; display: flex; align-items: flex-start; gap: 6px; padding: 16px 12px 0 20px; }
  header.back { padding-left: 12px; gap: 4px; }
  .over { gap: 2px; padding-left: 12px; margin-bottom: 12px; }
  .name { flex: 1; min-width: 0; display: flex; align-items: flex-start; gap: 4px; }
  h2 { flex: 1; min-width: 0; min-height: 28px; padding: 3px 0; font-size: var(--t-title); font-weight: 600; line-height: 1.35; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; overflow-wrap: anywhere; cursor: text; }
  h2.plain { cursor: default; }
  .none { color: var(--secondary); }
  input { flex: 1; min-width: 0; height: 28px; margin: 0 4px 0 -8px; padding: 0 8px; font-size: var(--t-title); font-weight: 600; border-radius: var(--item); background: var(--page); box-shadow: inset 0 0 0 2px var(--accent); user-select: text; -webkit-user-select: text; }
  .narrow input { background: var(--field); }
  .glink { flex: none; display: inline-flex; align-items: center; gap: 4px; width: fit-content; max-width: calc(100% - 40px); margin: 2px 20px 0; font-size: var(--t-second); font-weight: 500; color: var(--accent); text-align: left; }
  .glink:hover { text-decoration: underline; text-underline-offset: 2px; }
  .head { font-size: var(--t-second); font-weight: 600; line-height: 1.35; color: var(--secondary); cursor: default; } h2.head { padding-top: 6px; }
  .tool { flex: none; width: 28px; height: 28px; display: grid; place-items: center; color: var(--secondary); border-radius: var(--item); } .tool:hover { background: var(--hover); }
  .people { flex: 1 0 auto; height: 0; min-height: 132px; overflow-y: auto; display: flex; flex-direction: column; gap: 14px; padding: 12px 12px 14px 20px; }
  /* What goes under the choices fades out, and isn't cut. */
  .people::before, .people::after { content: ''; position: sticky; z-index: 1; flex: none; height: 12px; pointer-events: none; }
  .people::before { top: -12px; margin: -12px 0 -14px; background: linear-gradient(var(--panel-color), transparent); } .people::after { bottom: -14px; margin: -14px 0 -14px; height: 14px; background: linear-gradient(transparent, var(--panel-color)); }
  .head + .group, .head + .open, .head + .everyone { margin-top: -4px; }
  .everyone { display: flex; flex-wrap: wrap; gap: 6px; padding-right: 8px; }
  .everyone img { width: 28px; height: 28px; flex: none; }
  .member { display: flex; align-items: center; gap: 11px; } .member img { width: 36px; height: 36px; flex: none; }
  .nested { gap: 10px; } .nested img { width: 28px; height: 28px; }
  .mine { flex: none; border-radius: 50%; } .mine:hover { box-shadow: 0 0 0 2px var(--panel-color), 0 0 0 4px var(--outline); }
  .agents { position: relative; display: grid; gap: 6px; margin-top: 6px; padding-left: 32px; }
  .agents::before { content: ''; position: absolute; left: 17.25px; top: 3px; bottom: 3px; width: 1.5px; border-radius: 1px; background: var(--secondary); opacity: 0.24; }
  p { flex: 1; min-width: 0; display: grid; gap: 2px; overflow-wrap: anywhere; } b { font-weight: 500; } p span:not(.unseen) { font-size: var(--t-second); color: var(--secondary); }
  .open { display: flex; align-items: center; gap: 8px; } .open + .open { margin-top: -6px; }
  .revoke { flex: none; min-height: 28px; padding: 0 8px; font-size: var(--t-second); font-weight: 500; color: var(--accent); } .revoke:hover { background: var(--hover); }
  .choices { flex: none; display: grid; gap: 2px; padding: 6px 12px 14px; }
  .choice { display: flex; align-items: center; gap: 12px; min-height: 34px; padding: 4px 8px; } .choice:hover { background: var(--hover); } .choice > b { flex: 1; } .choice > i { flex: none; color: var(--secondary); }
  .choice > :global(svg) { margin-left: 2px; }
  .switch { position: relative; width: 32px; height: 18px; border-radius: var(--pill); background: var(--outline); transition: background var(--quick); }
  .switch::after { content: ''; position: absolute; inset: 2px auto 2px 2px; width: 14px; border-radius: inherit; background: var(--page); transition: translate var(--quick); }
  .switch.on { background: var(--accent); } .switch.on::after { translate: 14px 0; }
  .leave { display: flex; align-items: center; justify-content: center; gap: 8px; min-height: 36px; margin: 6px 8px 0; font-weight: 500; color: var(--alert); border-radius: var(--pill); background: var(--page); }
  .narrow .leave { background: var(--control); } .leave:hover { background: color-mix(in srgb, var(--page), var(--ink) 8%); }
  /* All of it scrolls, and nothing in it scrolls by itself. */
  :global(.phone) {
    aside { position: fixed; z-index: 21; min-height: min(70%, 560px); --panel-color: var(--page); }
    header { align-items: center; padding: 8px 4px 0 var(--side); } header.back, .over { padding-left: 4px; } .over { margin-bottom: 0; }
    .name { align-items: center; } h2, h2.head { padding: 0; margin: 6px 0; min-height: 0; } h2.head { font-size: var(--t-title); color: inherit; } input { height: 44px; margin: 0; padding: 0 12px; }
    .tool { width: 48px; height: 48px; } .member .tool { margin: -4px -8px -4px 0; }
    .glink { min-height: 48px; margin: -8px var(--side) 0; }
    .people { height: auto; flex: none; min-height: 0; overflow: visible; gap: 12px; padding: 12px var(--side) 16px; } .people::before, .people::after { display: none; }
    .head { margin-top: 4px; } .head + .group, .head + .open, .head + .everyone { margin-top: 0; }
    .member { min-height: 48px; } .member img { width: 40px; height: 40px; } .nested { min-height: 44px; } .nested img { width: 32px; height: 32px; } .agents { gap: 2px; margin-top: 2px; padding-left: 36px; } .agents::before { left: 19px; }
    .everyone { gap: 8px; } .everyone img { width: 36px; height: 36px; }
    .revoke { min-height: 48px; padding: 0 12px; margin-right: -12px; } :global(&.large) .change { display: none; }
    .choices { padding: 0 calc(var(--side) - 8px) 12px; } .choice { min-height: 52px; padding: 6px 8px; gap: 16px; }
    .leave { min-height: 48px; margin-top: 12px; }
    .switch { width: 46px; height: 28px; } .switch::after { inset: 3px auto 3px 3px; width: 22px; } .switch.on::after { translate: 18px 0; }
  }
  .problem { padding: 0 8px 4px; font-size: var(--t-second); color: var(--alert); }
</style>
