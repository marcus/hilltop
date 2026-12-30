<script lang="ts">
  import { store, type Joining } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import Entry from './Entry.svelte'
  import Welcome from './Welcome.svelte'

  let { joining }: { joining: Joining } = $props()
  let pasted = $state('')
  const invitation = $derived(joining.invitation), own = $derived(invitation?.own_device === true), refused = $derived(!!joining.used && !pasted)
  const title = $derived(!invitation ? 'Join with a Link' : invitation.text || (own ? 'Open this chat on this device' : `${invitation.inviter} invited you to a ${invitation.group ? 'group' : 'chat'}`))
  // A link that was taken up is out of the field, which is there for another one.
  $effect.pre(() => { if (joining.link) pasted = '' })
  const go = (e: SubmitEvent) => { e.preventDefault(); if (invitation) void store.join(); else void store.open(pasted || joining.link) }
</script>

<Welcome {title} face={invitation && store.inviterIcon(invitation)} problem={joining.used ? undefined : joining.problem} close={() => (store.joining = undefined)}>
  <form onsubmit={go}>
    {#if joining.busy && !invitation}<p role="status">Opening…</p>
    {:else if invitation}
      {#if !own}<Entry label="Your name" bind:value={store.name} oninput={() => store.keep()} icon={joining.icon ?? ''} photo={store.myPicture} first maxlength={80} />{/if}
      <button class="main" disabled={joining.busy || (!own && !store.name.trim())}>{own ? joining.busy ? 'Opening…' : 'Open Chat' : joining.busy ? 'Joining…' : 'Join'}</button>
    {:else}
      <Entry label="Paste your link" bind:value={pasted} oninput={() => store.pasted(pasted)} first />
      {#if !refused}
        {#if joining.link && !pasted}<button class="main">Try Again</button>{:else}<button class="main" disabled={!pasted.trim()}>Open</button>{/if}
      {/if}
    {/if}
  </form>
  <!-- It may have been the same person on another device, who only needs to sign in here. -->
  {#if refused}
    <p class="problem" role="alert">{joining.problem}</p>
    {#if !you.signedIn}
      <p class="ask">Was that you, on another device?</p>
      <button class="main" onclick={() => you.alreadyUse()}>I Already Use Hilltop</button>
    {/if}
  {/if}
</Welcome>

<style>
  form { width: 100%; display: grid; gap: 12px; }
  p { color: var(--secondary); text-align: center; text-wrap: balance; } .problem { color: var(--alert); } .ask { margin-top: 8px; color: var(--ink); }
</style>
