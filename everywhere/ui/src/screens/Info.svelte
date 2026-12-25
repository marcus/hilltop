<script lang="ts">
  import { tick, untrack } from 'svelte'
  import { cubicOut } from 'svelte/easing'
  import { about, audience, canPause, grouped, isActive, isMe, me, others, removal, terms, until } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { info, savedTitle } from '../lib/info.svelte'
  import { slide } from '../lib/motion'
  import { onlyOnce } from '../lib/press'
  import type { SharedKind } from '../lib/shared'
  import { shared } from '../lib/shared.svelte'
  import { store, type Item } from '../lib/store.svelte'
  import type { Chat, Member, Message, Open } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import IconPicker from './IconPicker.svelte'
  import Shared from './Shared.svelte'
  import SharedRow from './SharedRow.svelte'

  /** Who is here, the open invitations, what you're told about, and leaving. */
  let { chat, narrow, done, go }: { chat: Chat; narrow: boolean; done: () => void; go: (message: Message) => void } = $props()
  let panel = $state<HTMLElement>(), icon = $state<HTMLElement>(), choosing = $state(false)
  const id = $derived(chat.id), active = $derived(isActive(chat)), links = $derived(active ? info.links.get(id) ?? [] : [])
  const now = $derived(info.attention.get(id)), changed = $derived(chat.changed)
  $effect(() => { void changed; if (active) void info.refresh(id) })
  $effect(() => { void id; choosing = false })
  // What was shared, which takes the place of everything else here.
  let page = $state<SharedKind>()
  $effect(() => { void id; page = undefined })
  $effect(() => { void shared.refresh(chat) })
  export const focus = () => panel?.focus({ preventScroll: true })
  // The keyboard comes in when it asked for this. Over the chat there is nowhere else for it to be.
  $effect(() => { if (info.asked || narrow) untrack(() => { info.asked = false; focus() }) })
  /** Whatever had the keyboard may be gone. It never lands on the next button by itself. */
  async function after(done: Promise<unknown>) { await done; await tick(); if (!document.activeElement || document.activeElement === document.body) focus() }

  // The name. It stays a field for as long as there is something in it that isn't saved.
  let writing = $state(false), field = $state<HTMLInputElement>()
  const saved = $derived(savedTitle(chat)), title = $derived(store.names[id] ?? saved), editing = $derived(writing || store.names[id] !== undefined)
  $effect(() => { void id; writing = false })
  async function rename() { writing = true; await tick(); field?.select() }
  function typed(value: string) { if (value === saved) { delete store.names[id]; writing = true } else store.names[id] = value; store.keep() }
  function save() { const draft = title; writing = false; void info.rename(chat, draft); focus() }
  function named(e: KeyboardEvent) {
    if (e.isComposing || e.key !== 'Enter' && e.key !== 'Escape') return
    e.preventDefault(); e.stopPropagation()
    if (e.key === 'Enter') { save(); return }
    writing = false; delete store.names[id]; store.keep(); focus()
  }

  function under(e: MouseEvent, items: Item[]) { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); store.menu = { x: r.right - 190, y: r.bottom + 4, items } }
  const options = (e: MouseEvent, m: Member, name: string) => under(e, [{ name, alert: true, go: () => void after(info.remove(chat, m)) }])
  // The second press of two may find another invitation there.
  const revoke = (e: MouseEvent, l: Open) => { if (e.detail < 2) void after(info.revoke(id, l)) }

  const modes = [['everything', 'Everything'], ['people', 'People and Mentions'], ['threads', 'Threads and Mentions'], ['mentions', 'Mentions and Replies'], ['nothing', 'Nothing']] as const
  let clock = $state(Date.now())
  const snoozed = $derived((now?.snooze_until ?? 0) > clock ? now!.snooze_until! : undefined)
  $effect(() => { void now; clock = Date.now(); if (!snoozed) return; const t = setTimeout(() => (clock = Date.now()), Math.min(snoozed - Date.now() + 50, 2 ** 31 - 1)); return () => clearTimeout(t) })
  const told = $derived(snoozed ? `Snoozed until ${until(snoozed, clock)}` : modes.find(([m]) => m === now?.mode)?.[1] ?? 'Nothing')
  function notifications(e: MouseEvent) {
    const to = (...change: string[]) => () => void info.attend(id, ...change), at = (t: Date) => to('--until=' + t.toISOString())
    // Nine in the morning, when a day usually starts.
    const tomorrow = new Date(); tomorrow.setDate(tomorrow.getDate() + 1); tomorrow.setHours(9, 0, 0, 0)
    under(e, [
      ...modes.filter(([m]) => m !== 'threads' || now?.mode === m).map(([m, name]) => ({ name, on: now?.mode === m, go: to(m) })),
      ...(snoozed ? [{ name: 'End Snooze', line: true, go: to('--unsnooze') }] : [{ name: 'Snooze for an Hour', line: true, go: at(new Date(Date.now() + 3_600_000)) }, { name: 'Snooze Until Tomorrow', go: at(tomorrow) }]),
    ])
  }
  const slides = (_: Element) => { const { duration } = slide(); return { duration: narrow ? 0 : duration, easing: cubicOut, css: (_: number, u: number) => `transform: translateX(${u * 100}%)` } }
</script>

{#snippet member(m: Member, nested: boolean)}
  {const f = $derived(faceOf(chat, m))}{const remove = $derived(removal(chat, m))}
  <div class={['member', { nested }]}>
    {#if isMe(m) && active}<button class="mine" bind:this={icon} onclick={() => (choosing = true)} aria-haspopup="dialog" aria-label="Change Your Icon" title="Change Your Icon"><img src={picture(f.icon, f.kind)} alt="" /></button>
    {:else}<img src={picture(f.icon, f.kind)} alt="" />{/if}
    <p><b>{m.name}</b>{#if about(m, nested)}<span aria-hidden={nested}>{about(m, nested)}</span>{#if nested}<span class="unseen">{about(m)}</span>{/if}{/if}</p>
    {#if remove}<button class="tool" onclick={e => options(e, m, remove)} aria-haspopup="menu" aria-label="Options for {m.name}" title="Options for {m.name}"><Glyph name="more" size={16} /></button>{/if}
  </div>
{/snippet}

<!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
<aside class={{ narrow }} aria-label="Chat Info" tabindex="-1" bind:this={panel} in:slides onkeydown={e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); done() } }}>
  {#if page}
  <header class="over">
    <button class="tool" onclick={() => { page = undefined; void after(tick()) }} aria-label="Back to Chat Info" title="Back to Chat Info"><Glyph name="back" size={16} /></button>
    <h2 class="head">{shared.title(id)}</h2>
    <button class="tool" onclick={done} aria-label="Close Chat Info" title="Close Chat Info"><Glyph name="close" size={16} /></button>
  </header>
  <Shared {chat} bind:kind={page} {go} />
  {:else}
  <header>
    {#if active}
      <div class="name">
        {#if editing}<input bind:this={field} value={title} oninput={e => typed(e.currentTarget.value)} onkeydown={named} onblur={() => (writing = false)} placeholder="Chat name" aria-label="Chat name" spellcheck="false" autocomplete="off" />
        {:else}
          <!-- The button beside it does the same with the keyboard. -->
          <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions -->
          <h2 class={{ none: !title }} title={title || undefined} onclick={rename}>{title || 'Chat name'}</h2>
        {/if}
        <button class="tool" onmousedown={e => e.preventDefault()} onclick={() => editing ? save() : void rename()} aria-label={editing ? 'Save Chat Name' : 'Rename Chat'} title={editing ? 'Save Chat Name' : 'Rename Chat'}><Glyph name={editing ? 'check' : 'pencil'} size={16} /></button>
      </div>
    {:else}<h2 class="head">Chat Info</h2>{/if}
    <button class="tool" onclick={done} aria-label="Close Chat Info" title="Close Chat Info"><Glyph name="close" size={16} /></button>
  </header>
  <div class="people">
    <h3 class="head">{chat.members.length === 1 ? '1 member' : `${chat.members.length} members`}</h3>
    {#each grouped(chat) as [lead, ...agents] (idOf(lead!))}
      <div class="group">
        {@render member(lead!, false)}
        {#if agents.length}<div class="agents">{#each agents as a (idOf(a))}{@render member(a, true)}{/each}</div>{/if}
      </div>
    {/each}
    {#if links.length}
      <h3 class="head">Open invitations</h3>
      {#each links as l (l.id)}
        <div class="open"><p><b>{audience(l)}</b><span>{terms(l, store.now)}</span></p>{#if l.mine}<button class="revoke" onclick={e => revoke(e, l)} aria-label="Revoke Invitation">Revoke</button>{/if}</div>
      {/each}
    {/if}
  </div>
  {#if active || shared.kinds(id).length}
    <div class="choices">
      <SharedRow {chat} open={kind => { onlyOnce(); page = kind; void after(tick()) }} />
      {#if active}
      {#if store.problem && narrow}<p class="problem" role="alert">{store.problem}</p>{/if}
      {#if canPause(chat)}
        <button class="choice" role="switch" aria-checked={chat.agents_paused === true} title="Only a mention wakes an agent while they’re paused" onclick={() => void store.pause(id, !chat.agents_paused)}><Glyph name="pause" /><b>Pause Agents</b><i class={['switch', { on: chat.agents_paused }]}></i></button>
      {/if}
      {#if now}
        <button class="choice" onclick={notifications} aria-haspopup="menu" aria-label="Notifications: {told}"><Glyph name={snoozed || now.mode === 'nothing' ? 'bellOff' : 'bell'} /><p><b>Notifications</b><span>{told}</span></p><i><Glyph name="either" size={14} /></i></button>
      {/if}
      <button class="leave" onclick={() => { onlyOnce(); void info.leave(chat) }}><Glyph name="leave" size={16} />Leave Chat</button>
      {/if}
    </div>
  {/if}
  {/if}
  {#if choosing && icon}{const mine = $derived(me(chat)!)}<IconPicker anchor={icon} current={faceOf(chat, mine).icon} taken={others(chat).map(m => m.icon)} choose={name => void store.wearIcon(id, name)} close={() => (choosing = false)} />{/if}
</aside>

<style>
  aside { position: absolute; z-index: 6; inset: var(--header) 12px 12px auto; width: 288px; display: flex; flex-direction: column; overflow-y: auto; border-radius: var(--panel); background: var(--panel-color); outline: 0; --panel-color: var(--sidebar); }
  .narrow { inset: 0; width: auto; border-radius: 0; --panel-color: var(--page); }
  header { flex: none; display: flex; align-items: flex-start; gap: 6px; padding: 16px 12px 0 20px; }
  .over { gap: 2px; padding-left: 12px; margin-bottom: 12px; }
  .name { flex: 1; min-width: 0; display: flex; align-items: flex-start; gap: 4px; }
  h2 { flex: 1; min-width: 0; min-height: 28px; padding: 3px 0; font-size: var(--t-title); font-weight: 600; line-height: 1.35; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; overflow-wrap: anywhere; cursor: text; }
  .none { color: var(--secondary); }
  input { flex: 1; min-width: 0; height: 28px; margin: 0 4px 0 -8px; padding: 0 8px; font-size: var(--t-title); font-weight: 600; border-radius: var(--item); background: var(--page); box-shadow: inset 0 0 0 2px var(--accent); user-select: text; -webkit-user-select: text; }
  .narrow input { background: var(--field); }
  .head { font-size: var(--t-second); font-weight: 600; line-height: 1.35; color: var(--secondary); cursor: default; } h2.head { padding-top: 6px; }
  .tool { flex: none; width: 28px; height: 28px; display: grid; place-items: center; color: var(--secondary); border-radius: var(--item); } .tool:hover { background: var(--hover); }
  .people { flex: 1 0 auto; height: 0; min-height: 132px; overflow-y: auto; display: flex; flex-direction: column; gap: 18px; padding: 16px 12px 16px 20px; }
  /* What goes under the choices fades out, and isn't cut. */
  .people::before, .people::after { content: ''; position: sticky; z-index: 1; flex: none; height: 16px; pointer-events: none; }
  .people::before { top: -16px; margin: -16px 0 -18px; background: linear-gradient(var(--panel-color), transparent); } .people::after { bottom: -16px; margin: -18px 0 -16px; background: linear-gradient(transparent, var(--panel-color)); }
  .head + .group, .head + .open { margin-top: -4px; }
  .member { display: flex; align-items: center; gap: 11px; } .member img { width: 36px; height: 36px; flex: none; }
  .nested { gap: 10px; } .nested img { width: 28px; height: 28px; }
  .mine { flex: none; border-radius: 50%; } .mine:hover { box-shadow: 0 0 0 2px var(--panel-color), 0 0 0 4px var(--outline); }
  .agents { position: relative; display: grid; gap: 6px; margin-top: 6px; padding-left: 32px; }
  .agents::before { content: ''; position: absolute; left: 17.25px; top: 3px; bottom: 3px; width: 1.5px; border-radius: 1px; background: var(--secondary); opacity: 0.24; }
  p { flex: 1; min-width: 0; display: grid; gap: 2px; overflow-wrap: anywhere; } b { font-weight: 500; } p span:not(.unseen) { font-size: var(--t-second); color: var(--secondary); }
  .open { display: flex; align-items: center; gap: 8px; } .open + .open { margin-top: -6px; }
  .revoke { flex: none; min-height: 28px; padding: 0 8px; font-size: var(--t-second); font-weight: 500; color: var(--accent); } .revoke:hover { background: var(--hover); }
  .choices { flex: none; display: grid; gap: 4px; padding: 8px 12px 16px; }
  .choice { display: flex; align-items: center; gap: 12px; min-height: 36px; padding: 4px 8px; } .choice:hover { background: var(--hover); } .choice > b { flex: 1; } .choice > i { flex: none; color: var(--secondary); }
  .choice > :global(svg) { margin-left: 2px; }
  .switch { position: relative; width: 32px; height: 18px; border-radius: var(--pill); background: var(--outline); transition: background var(--quick); }
  .switch::after { content: ''; position: absolute; inset: 2px auto 2px 2px; width: 14px; border-radius: inherit; background: var(--page); transition: translate var(--quick); }
  .switch.on { background: var(--accent); } .switch.on::after { translate: 14px 0; }
  .leave { display: flex; align-items: center; justify-content: center; gap: 8px; min-height: 36px; margin: 8px 8px 0; font-weight: 500; color: var(--alert); border-radius: var(--pill); background: var(--page); }
  .narrow .leave { background: var(--control); } .leave:hover { background: color-mix(in srgb, var(--page), var(--ink) 8%); }
  .problem { padding: 0 8px 4px; font-size: var(--t-second); color: var(--alert); }
</style>
