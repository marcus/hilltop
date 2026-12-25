<script lang="ts">
  import { store } from '../lib/store.svelte'
  import { isWholePairing, signInTitle, whereTheCodeIs } from '../lib/devices'
  import { isWhole } from '../lib/chats'
  import { you } from '../lib/you.svelte'
  import Choice from './Choice.svelte'
  import Field from './Field.svelte'
  import Forgot from './Forgot.svelte'
  import Panel from './Panel.svelte'

  // On a computer that already has chats, which come along.
  let { pair = false, username: known = '' }: { pair?: boolean; username?: string } = $props()
  // svelte-ignore state_referenced_locally
  let mode = $state<'password' | 'pair' | 'forgot'>(pair ? 'pair' : 'password'), username = $state(known)
  let password = $state(''), link = $state('')
  const title = $derived(signInTitle(store.chats.length)), close = () => you.close()
  function go(to: typeof mode) { you.stopWaiting(); you.problem = ''; mode = to }
  async function signIn(e: SubmitEvent) { e.preventDefault(); if (username.trim() && password && await you.signIn(username, password)) close() }
  async function connect() { if (link.trim() && await you.pair(link)) close() }
</script>

<Panel title={mode === 'forgot' ? 'Reset Password' : 'Sign In'} onclose={close}>
  {#if mode === 'forgot'}<Forgot {username} done={close} back={() => go('password')} />
  {:else}
    <Choice label="Sign In With" value={mode} choices={[['password', 'Password'], ['pair', 'Pairing Link']]} choose={go} />
    {#if mode === 'password'}
      <form onsubmit={signIn}>
        <div class="fields">
          <Field bind:value={username} name="username" above="Username" label="robin" autocomplete="username" first />
          <Field bind:value={password} name="password" above="Password" label="Password" autocomplete="current-password" />
          <button type="button" class="link small-link" onclick={() => go('forgot')}>Forgot Password?</button>
        </div>
        {#if you.problem}<p class="wrong" role="alert">{you.problem}</p>{/if}
        <div class="acts"><button type="button" class="act" onclick={close}>Cancel</button><button class="act first" disabled={you.busy || !username.trim() || !password}>{you.busy ? 'Signing In…' : title}</button></div>
      </form>
    {:else}
      <form onsubmit={e => { e.preventDefault(); void connect() }}>
        <div class="fields">
          {#if you.waiting}<p class="waits plain" role="status" tabindex="-1" {@attach el => el.focus()}><span class="spin"></span>Waiting for approval on your other device…</p>
          {:else}
            <p class="small">{whereTheCodeIs} Copy its link and paste it here.</p>
            <Field bind:value={link} name="pairing" label="Paste pairing link" autocomplete="off" inputmode="url" first changed={() => { if (isWholePairing(link) || isWhole(link)) void connect() }} />
          {/if}
          {#if you.problem}<p class="wrong" role="alert">{you.problem}</p>{/if}
        </div>
        <div class="acts"><button type="button" class="act" onclick={close}>Cancel</button><button class="act first" disabled={you.waiting || you.busy || !link.trim()}>{you.waiting ? 'Waiting…' : title}</button></div>
      </form>
    {/if}
  {/if}
</Panel>

<style>
  .small-link { align-self: flex-start; font-size: var(--t-second); }
  .waits { display: flex; align-items: center; gap: 12px; padding: 8px 0; } .waits:focus { outline: 0; }
</style>
