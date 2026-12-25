<script lang="ts">
  import { you, type Tab } from '../lib/you.svelte'
  import Devices from './Devices.svelte'
  import General from './General.svelte'
  import Glyph from './Glyph.svelte'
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
  <div class="tabs" role="tablist" tabindex="-1" aria-label="Settings" onkeydown={key}>
    {#each tabs as [tab, name, symbol]}<button role="tab" aria-selected={tab === you.tab} tabindex={tab === you.tab ? 0 : -1} class={{ chosen: tab === you.tab }} onclick={() => (you.tab = tab)}><Glyph name={symbol} size={20} />{name}</button>{/each}
  </div>
  <div role="tabpanel" aria-label={tabs.find(([t]) => t === you.tab)![1]}>
    {#if you.tab === 'general'}<General />{:else if you.tab === 'notifications'}<Notices />{:else if you.tab === 'devices'}<Devices />{:else}<Version />{/if}
  </div>
</Panel>

<style>
  .tabs { display: flex; justify-content: center; gap: 4px; }
  button { min-width: 0; padding: 6px 10px; display: flex; flex-direction: column; align-items: center; gap: 4px; font-size: var(--t-detail); font-weight: 500; border-radius: var(--block); color: var(--secondary); }
  button:not(.chosen):hover { background: var(--hover); color: var(--ink); } .chosen { color: var(--ink); }
  @media (max-width: 420px) { .tabs { gap: 0; justify-content: space-between; } button { padding: 6px; } }
</style>
