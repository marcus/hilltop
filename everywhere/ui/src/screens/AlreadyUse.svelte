<script lang="ts">
  import { isWhole } from '../lib/chats'
  import { isWholePairing, stillSignedIn, whereTheCodeIs } from '../lib/devices'
  import { room } from '../lib/room.svelte'
  import { store } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import Field from './Field.svelte'
  import Welcome from './Welcome.svelte'

  // This computer has no chats yet, and you have some elsewhere.
  const mode = $derived(store.arriving ?? 'menu')
  let link = $state(''), username = $state(''), password = $state(''), who = $state(''), code = $state(''), next = $state(''), sent = $state(false)
  const title = $derived({ menu: 'I Already Use Hilltop', pair: { computer: 'Add This Computer', phone: 'Add This Phone', tablet: 'Add This Tablet' }[room.here], signIn: 'Sign In', forgot: 'Forgot Password' }[mode])
  function go(to: typeof store.arriving) { you.stopWaiting(); you.problem = ''; store.arriving = to }
  async function pair() { if (link.trim() && await you.pair(link)) link = '' }
  function submit(e: SubmitEvent) {
    e.preventDefault()
    if (mode === 'pair') void pair()
    else if (mode === 'signIn') void you.signIn(username, password)
    else if (sent) void you.finishReset(who, code, next)
    else void you.startReset(who).then(done => { if (done) sent = true })
  }
  /** The first thing on each part has the keyboard. While it waits that isn't Cancel: people press Return after pasting. */
  const put = (el: HTMLElement) => { void mode; void sent; el.querySelector<HTMLElement>(you.waiting ? '[role=status]' : 'input, button')?.focus() }
</script>

<Welcome {title} problem={you.problem} close={() => go(undefined)} back={mode === 'menu' ? undefined : () => { if (mode === 'forgot' && sent) { sent = false; you.problem = '' } else go('menu') }}>
  <form onsubmit={submit} {@attach put}>
    {#if mode === 'menu'}
      <button type="button" class="main" onclick={() => go('pair')}>Use a Pairing Link</button>
      <button type="button" class="main other" onclick={() => go('signIn')}>Sign In with Password</button>
      <button type="button" class="way" onclick={() => go('forgot')}>Forgot Password?</button>
    {:else if mode === 'pair'}
      {#if you.waiting}
        <span class="spin"></span><p role="status" tabindex="-1">Waiting for approval on your other device…</p>
        <button type="button" class="act" onclick={() => you.stopWaiting()}>Cancel</button>
      {:else}
        <p class="small">{whereTheCodeIs} Copy its link and paste it here.</p>
        <Field bind:value={link} name="pairing" label="Paste pairing link" autocomplete="off" inputmode="url" large changed={() => { if (isWholePairing(link) || isWhole(link)) void pair() }} />
        <button class="main" disabled={you.busy || !link.trim()}>Connect</button>
      {/if}
      <button type="button" class="way small" onclick={() => go('signIn')}>Sign In with Password Instead</button>
    {:else if mode === 'signIn'}
      <Field bind:value={username} name="username" label="Username" autocomplete="username" large />
      <Field bind:value={password} name="password" label="Password" autocomplete="current-password" large />
      <button class="main" disabled={you.busy || !username.trim() || !password}>{you.busy ? 'Signing In…' : 'Sign In'}</button>
      <button type="button" class="way small" onclick={() => { who = username; go('forgot') }}>Forgot Password?</button>
    {:else if sent}
      <p class="small">If that account has a recovery email, a 6‑digit code is on its way.</p>
      <Field bind:value={code} name="code" label="6‑digit code" autocomplete="one-time-code" inputmode="numeric" large />
      <Field bind:value={next} name="new-password" label="New password" autocomplete="new-password" large make />
      <button class="main" disabled={you.busy || code.trim().length !== 6 || !next}>{you.busy ? 'Resetting…' : 'Reset Password'}</button>
      <p class="small">{stillSignedIn}</p>
    {:else}
      <p class="small">Enter your username or email to get a 6‑digit reset code.</p>
      <Field bind:value={who} name="username" label="Username or email" autocomplete="username" large />
      <button class="main" disabled={you.busy || !who.trim()}>{you.busy ? 'Sending…' : 'Send Code'}</button>
      <p class="small">{stillSignedIn}</p>
    {/if}
  </form>
</Welcome>

<style>
  form { width: 100%; display: flex; flex-direction: column; align-items: center; gap: 12px; }
  p { color: var(--ink); text-align: center; text-wrap: balance; } p:focus { outline: 0; } .small { font-size: var(--t-second); }
  .other { background: var(--control); color: var(--ink); font-weight: 500; }
</style>
