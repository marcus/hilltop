<script lang="ts">
  import { phone } from '../lib/phone'
  import { store } from '../lib/store.svelte'
  import { you, type Tab } from '../lib/you.svelte'
  import Choice from './Choice.svelte'
  import Devices from './Devices.svelte'
  import General from './General.svelte'
  import Glyph from './Glyph.svelte'
  import Me from './Me.svelte'
  import Notices from './Notices.svelte'
  import Panel from './Panel.svelte'
  import Version from './Version.svelte'

  const tabs = [['general', 'General', 'gear'], ['notifications', 'Notifications', 'bell'], ['devices', 'Devices', 'devices'], ['updates', 'Updates', 'update']] as const satisfies [Tab, string, string][]
  function key(e: KeyboardEvent & { currentTarget: HTMLElement }) {
    const by = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0, to = tabs.findIndex(([t]) => t === you.tab) + by
    if (!by || !tabs[to]) return
    e.preventDefault(); you.tab = tabs[to][0];
    (e.currentTarget.children[to] as HTMLElement).focus()
  }
</script>

<Panel title="Settings" wide outside onclose={() => you.close()}>
  {#if phone}
    <!-- All on one page, in the iPhone's order. How large the words are, and when Hilltop runs, is for the phone's own settings. -->
    <div class="page">
      <Me />
      <h3>Appearance</h3><Choice label="Appearance" value={store.appearance} choices={[['auto', 'Auto'], ['light', 'Light'], ['dark', 'Dark']]} choose={look => { store.appearance = look; store.keep() }} />
      <h3>Notifications</h3><Notices />
      <h3>Devices</h3><Devices />
      {#if store.version}<p class="version">Hilltop {store.version}</p>{/if}
    </div>
  {:else}
  <div class="tabs" role="tablist" tabindex="-1" aria-label="Settings" onkeydown={key}>
    {#each tabs as [tab, name, symbol]}<button role="tab" aria-selected={tab === you.tab} tabindex={tab === you.tab ? 0 : -1} class={{ chosen: tab === you.tab }} onclick={() => (you.tab = tab)}><Glyph name={symbol} size={20} />{name}</button>{/each}
  </div>
  <div role="tabpanel" aria-label={tabs.find(([t]) => t === you.tab)![1]}>
    {#if you.tab === 'general'}<General />{:else if you.tab === 'notifications'}<Notices />{:else if you.tab === 'devices'}<Devices />{:else}<Version />{/if}
  </div>
  {/if}
</Panel>

<style>
  .tabs { display: flex; justify-content: center; gap: 4px; }
  button { min-width: 0; padding: 6px 10px; display: flex; flex-direction: column; align-items: center; gap: 4px; font-size: var(--t-detail); font-weight: 500; border-radius: var(--block); color: var(--secondary); }
  button:not(.chosen):hover { background: var(--hover); color: var(--ink); } .chosen { color: var(--ink); }
  @media (max-width: 420px) { .tabs { gap: 0; justify-content: space-between; } button { padding: 6px; } }
  .page { padding-bottom: 8px; } h3 { margin-top: 28px; padding-bottom: 8px; font-size: var(--t-second); font-weight: 600; color: var(--secondary); }
  .version { margin-top: 28px; text-align: center; font-size: var(--t-second); color: var(--secondary); }
</style>
