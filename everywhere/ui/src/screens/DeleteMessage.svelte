<script lang="ts">
  import { store } from '../lib/store.svelte'
  import type { Message } from '../lib/types'
  import Panel from './Panel.svelte'

  /** Asks once before a message of yours is deleted for everyone. */
  let { message }: { message: Message } = $props()
  const close = () => { store.deleting = undefined }
  const confirm = () => { const m = message; store.deleting = undefined; void store.deleteMessage(m) }
  const body = $derived((message.replies?.count ?? 0) > 0
    ? 'It will be gone for everyone here. The replies to it stay.'
    : 'It will be gone for everyone here.')
  const put = (el: HTMLElement) => el.focus({ preventScroll: true })
</script>

<Panel title="Delete this message?" role="alertdialog" outside={true} compact onclose={close}>
  <p id="delete-msg-body">{body}</p>
  <footer>
    <button type="button" class="act" {@attach put} onclick={close}>Cancel</button>
    <button type="button" class="act danger" onclick={confirm}>Delete</button>
  </footer>
</Panel>

<style>
  p { color: var(--secondary); line-height: 1.45; }
  footer { display: flex; justify-content: flex-end; gap: 8px; margin-top: 4px; }
  .danger { background: var(--alert); color: var(--on-button); }
  .danger:hover { filter: brightness(0.95); }
</style>