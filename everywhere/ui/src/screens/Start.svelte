<script lang="ts">
  import { people } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import Entry from './Entry.svelte'
  import Welcome from './Welcome.svelte'

  /** The first screen of all, and the one for another chat. */
  const isNew = $derived(!store.chats.length)
  // Settled once, so that no field comes or goes while someone types.
  const asksName = !store.name.trim() || !store.chats.length, asksTitle = store.chats.length > 0 || !!store.newTitle
</script>

<Welcome title={isNew ? 'Welcome to Hilltop' : 'New Chat'} problem={people.problem} close={isNew ? undefined : () => (store.starting = false)}>
  <form onsubmit={e => { e.preventDefault(); void people.start() }}>
    {#if asksName}<Entry label="Your name" bind:value={store.name} oninput={() => store.keep()} icon={store.usualIcon()} first maxlength={80} />{/if}
    {#if asksTitle}<Entry label="Chat name (optional)" bind:value={store.newTitle} oninput={() => store.keep()} first={!asksName} />{/if}
    <button class="main" disabled={people.busy || !store.name.trim()}>Start Chat</button>
  </form>
  <button class="way" onclick={() => store.startJoining()}>Have a link? Join a chat</button>
  {#if isNew}<button class="way" onclick={() => (store.arriving = 'menu')}>I Already Use Hilltop</button>{/if}
</Welcome>

<style>
  form { width: 100%; display: grid; gap: 12px; margin-bottom: 6px; }
</style>
