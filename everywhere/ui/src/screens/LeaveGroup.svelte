<script lang="ts">
  import { isActive } from '../lib/chats'
  import { chatsInGroup } from '../lib/groups'
  import { store } from '../lib/store.svelte'
  import type { ChatGroup } from '../lib/types'
  import Panel from './Panel.svelte'

  /** Asks before leaving a group, naming how many active chats go with it. */
  let { group }: { group: ChatGroup } = $props()
  const count = $derived(chatsInGroup(store.chats, group).filter(isActive).length)
  const note = $derived(count > 1 ? `You’ll leave all ${count} of its chats too, and need a new link to come back.` : 'You’ll need a new link to come back.')
  const cancel = () => { store.leavingGroup = undefined }
  const put = (el: HTMLElement) => el.focus({ preventScroll: true })
</script>

<Panel title="Leave {group.title}?" role="alertdialog" outside={true} compact onclose={cancel}>
  <p>{note}</p>
  <div class="actions">
    <button type="button" class="act" {@attach put} onclick={cancel}>Cancel</button>
    <button type="button" class="act red" onclick={() => void store.leaveGroup(group.id)}>Leave Group</button>
  </div>
</Panel>

<style>
  p { color: var(--secondary); line-height: 1.4; }
  .actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 4px; }
</style>