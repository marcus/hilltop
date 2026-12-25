<script lang="ts">
  import { picture } from '../lib/icons'
  import { store, type Joining } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import Glyph from './Glyph.svelte'
  import Valley from './Valley.svelte'

  let { joining }: { joining: Joining } = $props()
  let pasted = $state('')
  const invitation = $derived(joining.invitation), own = $derived(invitation?.own_device === true)
  const title = $derived(!invitation ? 'Join with a Link' : invitation.text || (own ? 'Open this chat on this device' : `${invitation.inviter} invited you to a chat`))
  const go = (e: SubmitEvent) => { e.preventDefault(); if (invitation) void store.join(); else void store.open(pasted || joining.link) }
  const put = (el: HTMLElement) => el.focus()
</script>

<main>
  <Valley />
  {#if store.chats.length}<button class="close" onclick={() => (store.joining = undefined)} aria-label="Close" title="Close"><Glyph name="close" /></button>{/if}
  <form onsubmit={go}>
    {#if invitation}<img src={picture(store.inviterIcon(invitation), 'person')} alt="" />{/if}
    <h1>{title}</h1>
    {#if joining.busy && !invitation}<p role="status">Opening…</p>
    {:else}
      {#if invitation}
        {#if !own}<label class="field"><img src={picture(joining.icon ?? '', 'person')} alt="" /><input bind:value={store.name} {@attach put} placeholder="Your name" aria-label="Your name" maxlength="80" spellcheck="false" /></label>{/if}
        <button class="main" disabled={joining.busy || (!own && !store.name.trim())}>{own ? joining.busy ? 'Opening…' : 'Open Chat' : joining.busy ? 'Joining…' : 'Join'}</button>
      {:else}
        <label class="field plain"><input bind:value={pasted} {@attach put} oninput={() => store.pasted(pasted)} placeholder="Paste your link" aria-label="Paste your link" spellcheck="false" /></label>
        {#if joining.link && !joining.used && !pasted}<button class="main">Try Again</button>
        {:else}<button class="main" disabled={!pasted.trim()}>Open</button>{/if}
      {/if}
    {/if}
    {#if joining.problem}<p class="problem" role="alert">{joining.problem}</p>{/if}
    {#if you.removed && !invitation && !joining.problem}<p>{you.removed}</p>{/if}
    {#if !you.signedIn && (joining.used || !invitation && !store.chats.length)}<button type="button" class="link" onclick={() => you.alreadyUse()}>I Already Use Hilltop</button>{/if}
  </form>
</main>

<style>
  main { position: relative; flex: 1; min-width: 0; height: 100%; overflow: hidden; background: var(--page); }
  form { position: relative; height: 60%; min-height: min-content; width: 100%; max-width: 336px; margin: 0 auto; padding: 24px; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 12px; }
  form > img { width: 68px; height: 68px; margin-bottom: 4px; }
  h1 { font-size: var(--t-screen); line-height: 1.2; font-weight: 600; text-align: center; margin-bottom: 8px; text-wrap: balance; }
  .field { width: 100%; height: 44px; display: flex; align-items: center; gap: 10px; padding: 0 16px 0 6px; border-radius: var(--pill); background: var(--page); box-shadow: inset 0 0 0 1px var(--outline); font-size: var(--t-large); }
  .field:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  .plain { padding-left: 18px; }
  .field img { width: 32px; height: 32px; } input { flex: 1; min-width: 0; height: 100%; user-select: text; -webkit-user-select: text; }
  p { color: var(--secondary); text-align: center; text-wrap: balance; } .problem { color: var(--alert); }
  .close { position: absolute; z-index: 1; top: 14px; right: 14px; width: 32px; height: 32px; display: grid; place-items: center; }
</style>
