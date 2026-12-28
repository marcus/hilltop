<script lang="ts">
  import { store } from '../lib/store.svelte'
  import type { Message } from '../lib/types'

  /** Asks once before a message of yours is deleted for everyone. */
  let { message }: { message: Message } = $props()
  const close = () => { store.deleting = undefined }
  const confirm = () => { const m = message; store.deleting = undefined; void store.deleteMessage(m) }
  const body = $derived((message.replies?.count ?? 0) > 0
    ? 'It will be gone for everyone here. The replies to it stay.'
    : 'It will be gone for everyone here.')

  let cancelBtn = $state<HTMLButtonElement>()
  $effect(() => { cancelBtn?.focus() })
  function key(e: KeyboardEvent) { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close() } }
</script>

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
<div class="behind" onclick={e => { if (e.target === e.currentTarget) close() }} onkeydown={key}>
  <div class="sheet floats" role="alertdialog" aria-modal="true" aria-labelledby="delete-msg-title" aria-describedby="delete-msg-body">
    <h2 id="delete-msg-title">Delete this message?</h2>
    <p id="delete-msg-body">{body}</p>
    <footer>
      <button type="button" class="act" bind:this={cancelBtn} onclick={close}>Cancel</button>
      <button type="button" class="act danger" onclick={confirm}>Delete</button>
    </footer>
  </div>
</div>

<style>
  .behind { position: fixed; z-index: 22; inset: 0; display: grid; place-items: center; padding: 16px; background: color-mix(in srgb, var(--page), transparent 45%); }
  .sheet { width: min(360px, 100%); padding: 20px; border-radius: var(--panel); display: grid; gap: 12px; }
  h2 { font-size: calc(17px * var(--chrome)); font-weight: 600; color: var(--ink); }
  p { color: var(--secondary); line-height: 1.45; }
  footer { display: flex; justify-content: flex-end; gap: 8px; margin-top: 6px; }
  .danger { background: var(--alert); color: var(--on-button); }
  .danger:hover { filter: brightness(0.95); }
</style>
