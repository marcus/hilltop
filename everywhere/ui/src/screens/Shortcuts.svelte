<script lang="ts">
  import { formats } from '../lib/formats'
  import { store } from '../lib/store.svelte'
  const keys = [
    ['Search, or go to a chat, a person or a message', 'Ctrl F  Ctrl K'], ['Next chat', 'Alt ↓'], ['Previous chat', 'Alt ↑'], ['New chat', 'Ctrl N'], ['Browse chats in group', 'Ctrl Alt B'], ['Join with a link', 'Ctrl O'], ['Invite someone', 'Ctrl Shift I'], ['Bring an agent', 'Ctrl Shift B'], ['Agents wait for their name', 'Ctrl Shift P'], ['Chat Info', 'Ctrl Alt I'], ['Mark as read or unread', 'Ctrl Shift R'],
    ['Go to the list', 'Ctrl L'], ['What you can do to a chat in it', 'Shift F10'], ['Only icons in the list', 'Ctrl Alt S'], ['Settings', 'Ctrl ,'], ['Text size', 'Ctrl +  −  0'], ['Close the window', 'Ctrl W'], ['Quit', 'Ctrl Q'],
    ['Send', 'Enter'], ['Edit last message', '↑'], ['Attach files', 'Ctrl Shift A'], ['Mark up a picture', 'Ctrl Shift M'], ['New line', 'Shift Enter'], ['Undo', 'Ctrl Z'], ...formats.map(f => [f.name, f.key]), ['Reply to the last message', 'Ctrl R'], ['Go to new replies', 'Ctrl Shift T'], ['Page through the chat', 'Page Up  Page Down'], ['Read with the keyboard', 'Esc'], ['Next message', 'J'], ['Previous message', 'K'],
    ['First and last message', 'G  Shift G'], ['Reply in thread', 'R'], ['React', 'E'], ['Everything else for a message', 'M'], ['Close thread', 'Esc'], ['Copy message', 'Y'], ['Back to writing', 'I'],
  ]
  // What you can't do in the chat that is open isn't here either.
  const bringing = ['Invite someone', 'Bring an agent', 'Agents wait for their name'], shown = $derived(store.selected?.only_chat ? keys.filter(([what]) => !bringing.includes(what!)) : keys)
  const put = (el: HTMLElement) => el.focus()
</script>

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
<div class="behind" onclick={() => (store.helping = false)}>
  <div class="panel floats" role="dialog" aria-label="Keyboard Shortcuts" tabindex="-1" {@attach put}>
    <h2>Keyboard Shortcuts</h2>
    <dl>{#each shown as [what, key]}<dt>{what}</dt><dd>{key}</dd>{/each}</dl>
  </div>
</div>

<style>
  .behind { position: fixed; z-index: 20; inset: 0; display: grid; place-items: center; padding: 12px; background: color-mix(in srgb, var(--page), transparent 45%); }
  .panel { width: 340px; max-width: 100%; max-height: 100%; overflow-y: auto; padding: 20px 24px; }
  .panel:focus { outline: 0; }
  h2 { font-size: var(--t-title); font-weight: 600; margin-bottom: 12px; }
  dl { display: grid; grid-template-columns: 1fr auto; gap: 8px 16px; } dt { color: var(--ink); } dd { color: var(--secondary); text-align: right; white-space: pre; }
</style>
