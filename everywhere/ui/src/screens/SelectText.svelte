<script lang="ts">
  import { store } from '../lib/store.svelte'
  import type { Message } from '../lib/types'
  import Panel from './Panel.svelte'

  /** Holding a message asks what to do with it. Here holding selects its words. */
  let { message }: { message: Message } = $props()
</script>

<Panel title="Select Text" onclose={() => (store.selecting = undefined)} outside><p class="picks">{message.text}</p></Panel>

<style>p { white-space: pre-wrap; overflow-wrap: anywhere; font-size: var(--t-message); line-height: 1.45; }</style>
