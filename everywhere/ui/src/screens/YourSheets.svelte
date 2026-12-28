<script lang="ts">
  import { room } from '../lib/room.svelte'
  import { nameOf } from '../lib/devices'
  import { you, type Sheet } from '../lib/you.svelte'
  import Field from './Field.svelte'
  import Panel from './Panel.svelte'

  // The small ones: one question each, and what it takes to do it.
  let { sheet }: { sheet: Sheet } = $props()
  const close = () => you.close()
  let password = $state(''), next = $state(''), also = $state(false), email = $state(you.email?.email ?? ''), code = $state(''), sent = $state(false)
  const others = $derived(you.devices.some(d => !d.current))
  const send = (f: () => Promise<boolean>) => (e: SubmitEvent) => { e.preventDefault(); void f().then(done => { if (done) close() }) }
</script>

{#snippet wrong()}{#if you.problem}<p class="wrong" role="alert">{you.problem}</p>{/if}{/snippet}
{#snippet acts(name: string, busy: string, ready: boolean, red = false)}
  <div class="acts"><button type="button" class="act" onclick={close}>Cancel</button><button class={['act', red ? 'red' : 'first']} disabled={you.busy || !ready}>{you.busy ? busy : name}</button></div>
{/snippet}

{#if sheet.kind === 'signOut'}
  <Panel title="Sign out of this {room.here}?" onclose={close}>
    <form onsubmit={send(() => you.signOut())}>
      <p class="plain">{!you.loaded || you.offline ? `Your chats are removed from this ${room.here}. You’ll need your password or another device to get them back.`
        : others ? `Your chats stay on your other devices and are removed from this ${room.here}.` : 'This is your only device. You’ll need your password to get these chats back.'}</p>
      {@render wrong()}{@render acts('Sign Out', 'Signing Out…', true, true)}
    </form>
  </Panel>
{:else if sheet.kind === 'changePassword'}
  <Panel title="Change Password" onclose={close}>
    <form onsubmit={send(() => you.changePassword(password, next))}>
      <input class="unseen" name="username" autocomplete="username" value={you.account.username} readonly tabindex="-1" aria-hidden="true" />
      <div class="fields">
        <Field bind:value={password} name="password" above="Current password" label="Current password" autocomplete="current-password" first />
        <Field bind:value={next} name="new-password" above="New password" label="New password" autocomplete="new-password" make />
      </div>
      {@render wrong()}{@render acts('Change Password', 'Saving…', !!password && !!next)}
    </form>
  </Panel>
{:else if sheet.kind === 'deleteAccount'}
  <Panel title="Delete Account?" onclose={close}>
    <form onsubmit={send(() => you.deleteAccount(password))}>
      <p class="plain">Deleting your account permanently removes your username, recovery email, and synced device list from the server and clears chats on this {room.here}. Other people’s chats stay intact.</p>
      <Field bind:value={password} name="password" above="Your password" label="Password" autocomplete="current-password" first />
      {@render wrong()}{@render acts('Delete Account', 'Deleting…', !!password, true)}
    </form>
  </Panel>
{:else if sheet.kind === 'removeDevice'}
  {const name = $derived(nameOf(sheet.device)), id = $derived(sheet.device.id)}
  <Panel title="Remove {name}?" onclose={close}>
    <form onsubmit={send(() => you.removeDevice(id, password, also ? next : undefined))}>
      <p class="plain">Its chats will be deleted from {name} and it will be signed out right away.</p>
      <Field bind:value={password} name="password" above="Your password" label="Password" autocomplete="current-password" first />
      <div class="also">
        <label><input type="checkbox" bind:checked={also} />Also change my password</label>
        <p class="small">Suggested if {name} was lost or stolen.</p>
        {#if also}<Field bind:value={next} name="new-password" label="New password" autocomplete="new-password" make />{/if}
      </div>
      {@render wrong()}{@render acts('Remove Device', 'Removing…', !!password && (!also || !!next), true)}
    </form>
  </Panel>
{:else if sheet.kind === 'email'}
  <Panel title={sent ? 'Confirm Email' : 'Recovery Email'} onclose={close}>
    {#if sent}
      <form onsubmit={send(() => you.confirmEmail(email, code))}>
        <p class="plain">Enter the 6‑digit code sent to {email.trim()}.</p>
        <Field bind:value={code} name="code" label="6‑digit code" autocomplete="one-time-code" inputmode="numeric" first />
        {@render wrong()}
        <div class="acts"><button type="button" class="act" onclick={() => { sent = false; you.problem = '' }}>Back</button><button class="act first" disabled={you.busy || code.trim().length !== 6}>{you.busy ? 'Checking…' : 'Confirm Email'}</button></div>
      </form>
    {:else}
      <form onsubmit={async e => { e.preventDefault(); if (await you.addEmail(email)) sent = true }}>
        <p class="small">Add an email to recover your chats if you forget your password. Skip it if you only want your devices and password to hold the key.</p>
        <Field bind:value={email} name="email" label="robin@example.org" autocomplete="email" inputmode="email" first />
        {@render wrong()}
        <div class="acts">
          {#if you.email?.email}<button type="button" class="act" disabled={you.busy} onclick={async () => { if (await you.removeEmail()) close() }}>Remove Email</button>{:else}<button type="button" class="act" onclick={close}>Cancel</button>{/if}
          <button class="act first" disabled={you.busy || !email.includes('@')}>{you.busy ? 'Sending…' : 'Send Code'}</button>
        </div>
      </form>
    {/if}
  </Panel>
{/if}

<style>
  .also { display: flex; flex-direction: column; gap: 12px; } .also .small { margin-top: -8px; }
  .also label { display: flex; align-items: center; gap: 8px; } .also input { width: 16px; height: 16px; accent-color: var(--button); }
  .also input:focus-visible { outline: 2px solid var(--accent); outline-offset: 1px; }
  :global(.phone) .also label { min-height: 48px; } :global(.phone) .also input { width: 22px; height: 22px; }
</style>
