<script lang="ts">
  import { isActive } from '../lib/chats'
  import { chatsInGroup } from '../lib/groups'
  import { store } from '../lib/store.svelte'
  import type { ChatGroup } from '../lib/types'

  /** Asks before leaving a group, naming how many active chats go with it. */
  let { group }: { group: ChatGroup } = $props()
  const count = $derived(chatsInGroup(store.chats, group).filter(isActive).length)
  const note = $derived(count > 1 ? `You’ll leave all ${count} of its chats too, and need a new link to come back.` : 'You’ll need a new link to come back.')
  const cancel = () => { store.leavingGroup = undefined }
  const put = (el: HTMLElement) => el.focus()
</script>

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
<div class="behind" onclick={e => { if (e.target === e.currentTarget) cancel() }} onkeydown={e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); cancel() } }}>
  <div class="dialog floats" role="alertdialog" aria-modal="true" aria-label="Leave {group.title}?">
    <h2>Leave {group.title}?</h2>
    <p>{note}</p>
    <div class="actions">
      <button type="button" class="act" {@attach put} onclick={cancel}>Cancel</button>
      <button type="button" class="act red" onclick={() => void store.leaveGroup(group.id)}>Leave Group</button>
    </div>
  </div>
</div>

<style>
  .behind { position: fixed; z-index: 22; inset: 0; display: grid; place-items: center; padding: 16px; background: color-mix(in srgb, var(--page), transparent 45%); }
  .dialog { width: min(360px, 100%); padding: 20px; border-radius: var(--panel); display: grid; gap: 12px; }
  h2 { font-size: calc(17px * var(--chrome)); font-weight: 600; color: var(--ink); }
  p { color: var(--secondary); line-height: 1.4; }
  .actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 4px; }
</style>
