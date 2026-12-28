<script lang="ts">
  import { lastActive, nameOf, symbolOf, type Device } from '../lib/devices'
  import { room } from '../lib/room.svelte'
  import { store } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import Glyph from './Glyph.svelte'

  const elsewhere = $derived(store.chats.some(c => c.on_other_device)), address = $derived(you.email?.email)
  $effect(() => { if (you.signedIn) { void you.refreshDevices(); void you.refreshEmail() } })
  const choose = (d: Device, x: number, y: number) => (store.menu = { x, y, items: [{ name: 'Remove…', alert: true, go: () => you.show({ kind: 'removeDevice', device: d }) }] })
</script>

<div class="page">
  {#if !you.signedIn}
    <div class="none">
      <Glyph name="devices" size={56} />
      <p>{store.chats.length ? `Your chats are ${elsewhere ? 'kept' : 'only'} on this ${room.here}. Add a device to have them there too.` : 'Use Hilltop on your other devices with the same chats.'}</p>
      <!-- With chats here, taking them further comes first. Without any, they are probably on another device. -->
      <div class="two"><button class={['act', { first: !store.chats.length }]} onclick={() => you.show({ kind: 'signIn' })}>Sign In</button><button class={['act', { first: store.chats.length > 0 }]} onclick={() => you.show({ kind: 'addDevice' })}>Add a Device</button></div>
      {#if you.problem && !you.sheet}<p class="wrong" role="alert">{you.problem}</p>{/if}
    </div>
  {:else}
    {#if you.notice}<p class="notice" role="status"><span>{you.notice}</span><button class="dots" onclick={() => (you.notice = '')} aria-label="Dismiss" title="Dismiss"><Glyph name="close" size={16} /></button></p>{/if}
    <ul>
      {#each you.known as d (d.id)}
        {const name = $derived(nameOf(d))}
        <li oncontextmenu={e => { if (!d.current) { e.preventDefault(); choose(d, e.clientX, e.clientY) } }}>
          <span class="symbol"><Glyph name={symbolOf(d.kind)} size={22} /></span>
          <span class="who"><span class="line" title={name}>{name}</span><small>{d.current ? `This ${room.here}` : lastActive(d, you.now)}</small></span>
          {#if !d.current}<button class="dots" aria-haspopup="menu" aria-label="Options for {name}" title="Options for {name}" onclick={e => { const r = e.currentTarget.getBoundingClientRect(); choose(d, r.right - 168, r.bottom + 4) }}><Glyph name="more" /></button>{/if}
        </li>
      {/each}
    </ul>
    <div class="add"><button class="act" onclick={() => you.show({ kind: 'addDevice' })}>Add a Device</button>{#if !you.loaded && you.offline}<small>Your other devices will show when you’re online.</small>{/if}</div>
    <hr />
    <div class="row"><span>Account</span><span class="value picks line">@{you.account.username}</span></div>
    {#if you.account.open_to_invitations !== undefined}
      <button type="button" class="row toggle-row" role="switch" aria-checked={you.account.open_to_invitations === true} onclick={() => void you.setOpenToInvitations(!you.account.open_to_invitations)}>
        <span class="who"><span>Open to Invitations</span><small>From people who know your username</small></span>
        <i class={['switch', { on: you.account.open_to_invitations === true }]}></i>
      </button>
    {/if}
    {#if you.email && (you.email.enabled || address)}<div class="row"><span>Recovery Email</span>{#if address}<span class="value picks line" title={address}>{address}</span>{/if}<button class="act" aria-label={address ? 'Change Recovery Email' : 'Add Recovery Email'} onclick={() => you.show({ kind: 'email' })}>{address ? 'Change…' : 'Add…'}</button></div>{/if}
    <div class="row"><span>Password</span><button class="act" aria-label="Change Password" onclick={() => you.show({ kind: 'changePassword' })}>Change…</button></div>
    {#if you.problem && !you.sheet}<p class="wrong" role="alert">{you.problem}</p>{/if}
    <hr />
    <div class="end"><button class="act" onclick={() => you.show({ kind: 'signOut' })}>Sign Out</button><button class="act delete" onclick={() => you.show({ kind: 'deleteAccount' })}>Delete Account…</button></div>
  {/if}
</div>

<style>
  .page { display: flex; flex-direction: column; }
  .none { display: flex; flex-direction: column; align-items: center; gap: 12px; padding: 8px 0; text-align: center; color: var(--secondary); } .none p { color: var(--ink); text-wrap: balance; }
  .two { display: flex; flex-wrap: wrap; justify-content: center; gap: 12px; margin-top: 4px; }
  .notice { display: flex; align-items: center; gap: 8px; padding-bottom: 8px; } .notice span { flex: 1; min-width: 0; overflow-wrap: anywhere; }
  ul { list-style: none; padding: 0; } li { display: flex; align-items: center; gap: 12px; min-height: 44px; padding: 5px 0; }
  .symbol { width: 28px; flex: none; display: grid; place-items: center; color: var(--secondary); }
  .who { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; } small { font-size: var(--t-second); color: var(--secondary); }
  .dots { width: 28px; height: 28px; flex: none; margin-right: -5px; display: grid; place-items: center; color: var(--secondary); } .dots:hover { background: var(--control); color: var(--ink); }
  .add { display: flex; flex-wrap: wrap; align-items: center; gap: 12px; margin-top: 6px; }
  hr { width: 100%; height: 1px; border: 0; background: var(--divider); margin: 14px 0 8px; } .row ~ hr { margin: 8px 0 14px; }
  .end { display: flex; flex-wrap: wrap; justify-content: flex-end; gap: 8px; } .delete { color: var(--alert); }
  .toggle-row { width: 100%; text-align: left; padding: 6px 0; border-radius: var(--item); }
  .switch { flex: none; position: relative; width: 32px; height: 18px; border-radius: var(--pill); background: var(--outline); transition: background var(--quick); }
  .switch::after { content: ''; position: absolute; inset: 2px auto 2px 2px; width: 14px; border-radius: inherit; background: var(--page); transition: translate var(--quick); }
  .switch.on { background: var(--accent); } .switch.on::after { translate: 14px 0; }
  :global(.phone) :is(li, .toggle-row) { min-height: 56px; } :global(.phone .panel) .toggle-row > .who { flex: 1; white-space: normal; } :global(.phone) .dots { width: 48px; height: 48px; margin-right: -12px; } :global(.phone) .end { justify-content: space-between; }
  :global(.phone) .switch { width: 46px; height: 28px; } :global(.phone) .switch::after { inset: 3px auto 3px 3px; width: 22px; } :global(.phone) .switch.on::after { translate: 18px 0; }
</style>
