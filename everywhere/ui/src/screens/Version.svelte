<script lang="ts">
  import { checkForUpdate, openLink } from '../lib/hilltop'
  import { store } from '../lib/store.svelte'
  import icon from '../../../icon.png'

  const isAndroid = navigator.userAgent.includes('Android')

  // The same words as AppUpdate.swift, but an update goes in when Hilltop quits.
  const says = $derived.by(() => {
    const { state, version } = store.update
    switch (state) {
      case 'checking': return 'Checking for a new version…'
      case 'current': return 'You have the newest Hilltop.'
      case 'failed': return 'Hilltop couldn’t get the update. It will try again by itself.'
      case 'downloading': return `Downloading Hilltop ${version}…`
      case 'ready': return isAndroid ? `Hilltop ${version} is ready. Restart to use it now.` : `Hilltop ${version} is ready. Restart to use it now, or it goes in when you quit Hilltop.`
      default: return 'Hilltop keeps itself up to date.'
    }
  })
</script>

<div>
  <img src={icon} alt="" />
  <h3>Hilltop {store.version}</h3>
  {#if store.update.state !== 'off'}
    <p class="plain" role="status">{says}</p>
    {#if store.update.state === 'ready'}<button class="act first" onclick={() => void store.restartToUpdate()}>Restart to Update</button>
    {:else if store.update.state === 'checking' || store.update.state === 'downloading'}<span class="busy"><span class="spin"></span></span>
    {:else}<button class="act" onclick={() => void checkForUpdate()}>Check for Updates</button>{/if}
  {:else if store.byHand}
    <p class="plain">This copy doesn’t update itself. New versions are on Hilltop’s website.</p>
    <button class="act" onclick={() => void openLink('https://hilltop.opentangle.com/#linux')}>Open Website</button>
  {:else}
    <p class="plain">{store.version && !store.isWindows ? (isAndroid ? 'Google Play keeps Hilltop up to date.' : 'Your system’s package manager keeps Hilltop up to date.') : 'This copy was built from source and doesn’t update itself.'}</p>
  {/if}
</div>

<style>
  div { display: flex; flex-direction: column; align-items: center; text-align: center; } img { width: 80px; height: 80px; }
  h3 { margin-top: 8px; font-size: var(--t-title); font-weight: 600; } p { margin-top: 4px; text-wrap: balance; } button, .busy { margin-top: 12px; }
  /* In the button's place, at its height, so nothing moves. */
  .busy { height: 36px; display: grid; place-items: center; }
</style>
