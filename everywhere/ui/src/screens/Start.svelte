<script lang="ts">
  import { people } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import Entry from './Entry.svelte'
  import Welcome from './Welcome.svelte'

  /** The first screen of all, and the one for another chat. */
  const isNew = $derived(!store.chats.length)
  // Settled once, so that no field comes or goes while someone types.
  const asksName = !store.name.trim() || !store.chats.length, asksTitle = store.chats.length > 0 || !!store.newTitle
</script>

<Welcome title={isNew ? 'Welcome to Hilltop' : 'New Chat'} problem={people.problem} close={isNew ? undefined : () => (store.starting = false)}>
  {#if isNew && you.removed}<p role="status">{you.removed}</p>{/if}
  <form onsubmit={e => { e.preventDefault(); void people.start() }}>
    {#if asksName}<Entry label="Your name" bind:value={store.name} oninput={() => store.keep()} icon={store.usualIcon()} first maxlength={80} />{/if}
    {#if asksTitle}<Entry label="Chat name (optional)" bind:value={store.newTitle} oninput={() => store.keep()} first={!asksName} />{/if}
    <button class="main" disabled={people.busy || !store.name.trim()}>Start Chat</button>
  </form>
  <button class="way" onclick={() => store.startJoining()}>Have a link? Join a chat</button>
  {#if isNew && !you.signedIn}<button class="way" onclick={() => you.alreadyUse()}>I Already Use Hilltop</button>
  <!-- There is no list yet, with your icon to press. -->
  {:else if isNew}<button class="way" onclick={() => (you.settings = true)}>Settings</button>{/if}
</Welcome>

<style>
  form { width: 100%; display: grid; gap: 12px; margin-bottom: 6px; } p { text-align: center; text-wrap: balance; }
</style>
