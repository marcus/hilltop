<script lang="ts">
  import { you } from '../lib/you.svelte'
  import Devices from './Devices.svelte'
  import Panel from './Panel.svelte'
</script>

<Panel title="Settings" wide outside onclose={() => you.close()}>
  <Devices />
</Panel>
