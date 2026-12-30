<script lang="ts">
  import { store } from '../lib/store.svelte'
  import type { ChatGroup } from '../lib/types'
  import ChatRows from './ChatRows.svelte'
  import Panel from './Panel.svelte'

  /** Every chat of a group that you can open or join. */
  let { group }: { group: ChatGroup } = $props()
  const close = () => { store.browsingIn = undefined; store.wrong('') }
</script>

<Panel title="Chats in {group.title}" outside={true} compact onclose={close}>
  <div class="rows"><ChatRows {group} gone={close} /></div>
  {#if store.problem}<p class="wrong" role="alert">{store.problem}</p>
  {:else if !store.openChats.has(group.id)}<span class="spin" aria-label="Looking for chats"></span>{/if}
  <div class="acts">
    {#if store.problem}<button type="button" class="act" onclick={() => store.browse(group.id)}>Try Again</button>{/if}
    <button type="button" class="act new" onclick={() => store.beginStartingIn(group.id)}>New Chat</button>
  </div>
</Panel>

<style>
  .rows { margin-top: -6px; } .new { margin-left: auto; } .spin { justify-self: center; align-self: center; }
</style>
