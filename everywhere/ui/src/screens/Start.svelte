<script lang="ts">
  import { groupLetters } from '../lib/groups'
  import { invitationLine, invitationTitle } from '../lib/invitations'
  import { people } from '../lib/people.svelte'
  import { store } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import AskRow from './AskRow.svelte'
  import Entry from './Entry.svelte'
  import Welcome from './Welcome.svelte'

  /** The first screen of all. */
</script>

<Welcome title="Welcome to Hilltop" problem={people.problem}>
  {#if you.removed}<p role="status">{you.removed}</p>{/if}
  {#if store.invitations.length}
    <div class="invites">
      {#each store.invitations as inv (inv.id)}
        {const title = $derived(invitationTitle(inv))}
        <AskRow
          tile={groupLetters(title)} {title} text={invitationLine(inv)}
          problem={store.invitationProblem?.id === inv.id ? store.invitationProblem.why : undefined}
          yes={store.accepting === inv.id ? 'Joining…' : 'Join'} no="Ignore" busy={!!store.accepting}
          onyes={() => void store.acceptInvitation(inv.id, store.name.trim() || you.account.username)}
          onno={() => void store.ignoreInvitation(inv.id)}
        />
      {/each}
    </div>
  {/if}
  <form onsubmit={e => { e.preventDefault(); void people.start() }}>
    <Entry label="Your name" bind:value={store.name} oninput={() => store.keep()} icon={store.usualIcon()} photo={store.myPicture} first maxlength={80} />
    <button class="main" disabled={people.busy || !store.name.trim()}>Start Chat</button>
  </form>
  <button class="way" onclick={() => store.startJoining()}>Have a link? Join a chat</button>
  {#if !you.signedIn}<button class="way" onclick={() => you.alreadyUse()}>I Already Use Hilltop</button>
  <!-- There is no list yet, with your icon to press. -->
  {:else}<button class="way" onclick={() => (you.settings = true)}>Settings</button>{/if}
</Welcome>

<style>
  form { width: 100%; display: grid; gap: 12px; margin-bottom: 6px; } p { text-align: center; text-wrap: balance; }
  .invites { width: 100%; display: grid; gap: 12px; margin-bottom: 4px; }
</style>
