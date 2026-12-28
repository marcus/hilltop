<script lang="ts">
  import { room } from '../lib/room.svelte'
  import { codeOf, nameOf, symbolOf } from '../lib/devices'
  import { copy } from '../lib/hilltop'
  import { you } from '../lib/you.svelte'
  import Code from './QR.svelte'
  import Field from './Field.svelte'
  import Glyph from './Glyph.svelte'
  import Panel from './Panel.svelte'

  // A username and password, once. Then the code, and whoever asks to be added with it.
  let username = $state(''), password = $state(''), taken = $state(false), copied = $state('')
  const close = () => { you.stopPairing(); you.close() }
  $effect(() => {
    if (!you.signedIn) return
    let timer = 0, over = false
    const look = async () => { if (you.pairing && you.asking?.state === 'waiting') await you.poll(); if (!over) timer = window.setTimeout(look, 1500) }
    // Creating the account may not be quite done.
    const begin = () => { if (over) return; if (you.busy) timer = window.setTimeout(begin, 50); else { void you.startPairing(); void look() } }
    timer = window.setTimeout(begin)
    return () => { over = true; clearTimeout(timer); you.stopPairing() }
  })
  async function create(e: SubmitEvent) { e.preventDefault(); if (username.trim() && password) taken = await you.create(username, password) === 'taken' }
  async function approve() { if (await you.approve()) close() }
  const put = (el: HTMLElement) => el.focus()
</script>

<Panel title="Add a Device" onclose={close} center={you.signedIn}>
  {#if !you.signedIn}
    <form onsubmit={create}>
      <p class="plain">Choose a username and password. You only do this once, and they bring your chats back if you lose this {room.here}.</p>
      <div class="fields">
        <div class="named">
          <Field bind:value={username} name="username" above="Username" label="robin" autocomplete="username" first changed={() => { taken = false; you.problem = '' }} />
          <!-- The same place says that a name is taken, so nothing moves. -->
          <p class={taken ? 'wrong' : 'small'} role={taken ? 'alert' : undefined}>{taken ? you.problem : 'Already have one?'} <button type="button" class="link" onclick={() => you.show({ kind: 'signIn', username })}>Sign In</button></p>
        </div>
        <Field bind:value={password} name="new-password" above="Password" label="Password" autocomplete="new-password" make />
      </div>
      {#if !taken && you.problem}<p class="wrong" role="alert">{you.problem}</p>{/if}
      <div class="acts"><button type="button" class="act" onclick={close}>Cancel</button><button class="act first" disabled={you.busy || !username.trim() || !password}>{you.busy ? 'One Moment…' : 'Continue'}</button></div>
    </form>
  {:else if you.asking?.state === 'requested'}
    {const name = $derived(nameOf({ name: you.asking.device_name, kind: you.asking.device_kind }))}
    <div class="stack">
      <span class="symbol"><Glyph name={symbolOf(you.asking.device_kind)} size={32} /></span>
      <h3>Approve {name}?</h3>
      <p class="small">This will give {name} access to all your chats on @{you.account.username}.</p>
      {#if you.problem}<p class="wrong" role="alert">{you.problem}</p>{/if}
      <div class="acts both"><button class="act" onclick={close}>Cancel</button><button class="act first" disabled={you.busy} onclick={approve} {@attach put}>{you.busy ? 'Approving…' : 'Approve'}</button></div>
    </div>
  {:else if you.pairing}
    {const url = $derived(you.pairing.url)}
    <div class="stack">
      <Code text={codeOf(url)} />
      <p class="small">With Hilltop on your iPhone or iPad, point its camera at this code.<br />On a computer, choose I Already Use Hilltop, or sign in as @{you.account.username} in Settings&nbsp;→ Devices.</p>
      {#if you.problem}<p class="wrong" role="alert">{you.problem}</p>{/if}
      <div class="acts both"><button class="act" onclick={async () => { if (await copy(url)) copied = url }}><span class="either"><span aria-hidden="true">Copy Pairing Link</span><span>{copied === url ? 'Copied' : 'Copy Pairing Link'}</span></span></button><button class="act first" onclick={close}>Done</button></div>
    </div>
  {:else if you.problem}
    <div class="stack"><p class="alert" role="alert">{you.problem}</p><button class="act first" onclick={() => you.startPairing()}>Try Again</button></div>
  {:else}<div class="stack wait" role="status" aria-label="One moment"><span class="spin"></span></div>{/if}
</Panel>

<style>
  .named { display: flex; flex-direction: column; gap: 8px; }
  .stack { display: flex; flex-direction: column; align-items: center; gap: 16px; }
  .symbol { color: var(--accent); } h3 { font-size: var(--t-title); font-weight: 600; overflow-wrap: anywhere; }
  .both { justify-content: center !important; } .alert { color: var(--alert); } .wait { padding: 48px 0; }
  /* The button keeps its width when its words change. */
  .either { display: grid; } .either > * { grid-area: 1 / 1; } .either > :first-child { visibility: hidden; }
</style>
