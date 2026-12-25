<script lang="ts">
  import { stillSignedIn } from '../lib/devices'
  import { you } from '../lib/you.svelte'
  import Field from './Field.svelte'

  let { username, done, back }: { username: string; done: () => void; back: () => void } = $props()
  // svelte-ignore state_referenced_locally
  let who = $state(username), code = $state(''), password = $state(''), sent = $state(false)
  async function go(e: SubmitEvent) {
    e.preventDefault()
    if (sent) { if (await you.finishReset(who, code, password)) done() } else if (await you.startReset(who)) sent = true
  }
</script>

<form onsubmit={go}>
  <div class="fields">
    {#if sent}
      <p class="small">If that account has a recovery email, a 6‑digit code is on its way.</p>
      <Field bind:value={code} name="code" label="6‑digit code" autocomplete="one-time-code" inputmode="numeric" first />
      <Field bind:value={password} name="new-password" label="New password" autocomplete="new-password" make />
    {:else}
      <p class="small">Enter your username or email to get a 6‑digit reset code.</p>
      <Field bind:value={who} name="username" label="Username or email" autocomplete="username" first />
    {/if}
    <p class="small">{stillSignedIn}</p>
    {#if you.problem}<p class="wrong" role="alert">{you.problem}</p>{/if}
  </div>
  <div class="acts">
    <button type="button" class="act" onclick={() => { you.problem = ''; if (sent) sent = false; else back() }}>Back</button>
    {#if sent}<button class="act first" disabled={you.busy || code.trim().length !== 6 || !password}>{you.busy ? 'Resetting…' : 'Reset Password'}</button>
    {:else}<button class="act first" disabled={you.busy || !who.trim()}>{you.busy ? 'Sending…' : 'Send Code'}</button>{/if}
  </div>
</form>
