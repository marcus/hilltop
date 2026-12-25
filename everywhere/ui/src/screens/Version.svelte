<script lang="ts">
  import { store } from '../lib/store.svelte'
  import icon from '../../../icon.png'
</script>

<div>
  <img src={icon} alt="" />
  <h3>Hilltop {store.version}</h3>
  <p class="plain">{store.version ? 'Your system’s package manager keeps Hilltop up to date.' : 'This copy was built from source and doesn’t update itself.'}</p>
</div>

<style>
  div { display: flex; flex-direction: column; align-items: center; text-align: center; } img { width: 80px; height: 80px; }
  h3 { margin-top: 8px; font-size: var(--t-title); font-weight: 600; } p { margin-top: 4px; text-wrap: balance; }
</style>
