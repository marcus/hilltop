<script lang="ts">
  import { closes } from '../lib/back'
  import { placeOf } from '../lib/chats'
  import { phone } from '../lib/phone'
  import { stays } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { Message } from '../lib/types'
  import Writing from './Writing.svelte'

  /** The words of a message you're editing, in their own place. Enter saves them and Esc leaves the message as it was. */
  let { message, thread, turn }: { message: Message; thread?: string; turn: (by: number) => void } = $props()
  const place = $derived(placeOf(message.chat, thread))
  const text = $derived(store.editText(message))
  let field = $state<Writing>()

  if (phone) $effect(() => closes(cancel))
  const save = () => void store.saveEdit(place)
  function cancel() { store.cancelEdit(place) }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class={['edit', { thread: !!thread }]} onkeydown={e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); cancel() } }}>
  <Writing bind:this={field} {text} write={text => store.writeEdit(message, text)} done={save} {cancel} {turn} label="Edit Message" takes />
  <div class="actions">
    <button class="act" onmousedown={stays} onclick={cancel}>Cancel</button>
    <button class="act first" disabled={!text.trim()} onmousedown={stays} onclick={() => { field?.finish(); save() }}>Save</button>
  </div>
</div>

<style>
  /* The words stay in their column. In a narrow place the box has the margin too, where a message has its button. */
  .edit { margin-left: -12px; padding: 8px 12px; border-radius: var(--row); background: var(--page); box-shadow: inset 0 0 0 1px var(--outline); display: grid; gap: 6px; }
  .edit.thread { margin-right: -32px; }
  @container (max-width: 409px) { .edit { margin-right: -32px; } }
  :global(.phone) .edit { margin: 0; padding: 10px 12px; } :global(.phone) .edit > :global(.bar) { margin: 0 -12px; } :global(.phone) .actions .act { height: auto; min-height: 48px; padding: 8px 20px; }
  .actions { display: flex; justify-content: flex-end; gap: 8px; }
  .actions .act { min-height: 28px; height: 28px; padding: 0 12px; font-size: var(--t-control); white-space: nowrap; }
</style>
