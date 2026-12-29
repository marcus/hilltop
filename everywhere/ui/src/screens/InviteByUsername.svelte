<script lang="ts">
  import { cleanUsername } from '../lib/invitations'
  import { store } from '../lib/store.svelte'

  /** Asks someone by username, beside the link. Only shown once you have a username yourself. */
  let { chat, everything, onlyChat }: { chat: string; everything: boolean; onlyChat: boolean } = $props()

  let typed = $state(''), asked = $state<string>(), problem = $state<string>(), working = $state(false)
  let field = $state<HTMLInputElement>()
  const username = $derived(cleanUsername(typed))

  // What it says is about the last one, and the next is asked in another way.
  $effect(() => { void everything; void onlyChat; asked = undefined; problem = undefined })
  function onInput(value: string) {
    typed = value
    if (value) { problem = undefined; asked = undefined }
  }
  async function send() {
    const name = username
    if (!name || working) return
    working = true; problem = undefined; asked = undefined
    const err = await store.inviteByUsername(name, chat, everything, onlyChat)
    working = false
    if (err) problem = err
    else { asked = name; typed = ''; field?.focus() }
  }
</script>

<div class="by-user">
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="field" onclick={e => { if (e.target === e.currentTarget) field?.focus() }}>
    <span class="at" aria-hidden="true">@</span>
    <input
      bind:this={field}
      value={typed}
      oninput={e => onInput(e.currentTarget.value)}
      onkeydown={e => { if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); void send() } }}
      placeholder="username"
      aria-label="Invite by Username"
      spellcheck="false"
      autocomplete="off"
    />
    {#if username}
      <button type="button" class="send" disabled={working} onclick={() => void send()}>Invite</button>
    {/if}
  </div>
  {#if problem}
    <p class="note alert" role="alert">{problem}</p>
  {:else if asked}
    <p class="note" role="status">Invitation sent to @{asked}.</p>
  {/if}
</div>

<style>
  .by-user { display: grid; gap: 6px; }
  .field { display: flex; align-items: center; gap: 2px; min-height: 34px; padding: 0 12px; border-radius: var(--pill); background: var(--field); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--outline), var(--page) 35%); cursor: text; }
  .field:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  .at { flex: none; color: var(--secondary); }
  input { flex: 1; min-width: 0; height: 32px; color: var(--ink); user-select: text; -webkit-user-select: text; }
  .send { flex: none; padding: 0 2px 0 8px; min-height: 32px; font-weight: 500; color: var(--accent); }
  .send:disabled { opacity: 0.55; }
  .note { padding: 0 12px; font-size: var(--t-second); color: var(--secondary); text-align: left; }
  .alert { color: var(--alert); }
  :global(.phone) .field { min-height: 48px; padding: 0 16px; } :global(.phone) input, :global(.phone) .send { height: 48px; }
</style>
