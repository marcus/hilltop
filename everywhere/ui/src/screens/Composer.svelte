<script lang="ts">
  import { others, ownership, placeOf } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { files } from '../lib/files.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Attach from './Attach.svelte'
  import Glyph from './Glyph.svelte'
  import Tray from './Tray.svelte'

  /** `up` goes to what was said, `out` is what Esc does. */
  let { chat, thread, up, out }: { chat: Chat; thread?: string; up: () => void; out: () => void } = $props()
  const place = $derived(placeOf(chat.id, thread)), says = $derived(thread ? 'Reply' : 'Message'), problem = $derived(store.problemIn(thread))
  let field = $state<HTMLTextAreaElement>()
  const text = $derived(store.drafts[place] ?? '')
  export const focus = () => field?.focus({ preventScroll: true })

  // It grows with the words, up to a little less than half the window.
  $effect(() => {
    void text; void store.step
    if (!field) return
    field.style.height = '0'
    field.style.height = Math.min(field.scrollHeight, innerHeight * 0.4) + 'px'
  })

  // Finishing a name after @.
  let typed = $state<string>(), choice = $state(0), refused = $state<string>()
  const found = $derived.by(() => {
    if (typed === undefined || typed === refused) return []
    const t = typed.toLowerCase(), all = others(chat).filter(m => m.name.toLowerCase().startsWith(t))
    return all.some(m => m.name.toLowerCase() === t) ? [] : all.slice(0, 6)
  })
  function look() {
    const at = field && field.selectionStart === field.selectionEnd ? field.value.slice(0, field.selectionStart).match(/(?:^|[\s(])@([^\s@]*)$/)?.[1] : undefined
    if (at !== typed) { typed = at; choice = 0; if (at === undefined) refused = undefined }
  }
  function finish(name: string) {
    if (!field || typed === undefined) return
    const end = field.selectionStart
    field.setRangeText(name + ' ', end - typed.length, end, 'end')
    store.write(place, field.value); look(); focus()
  }

  function key(e: KeyboardEvent) {
    // While an input method is choosing characters, Enter and the arrows are its own.
    if (e.isComposing || e.keyCode === 229) return
    if (found.length) {
      const n = found.length
      if (e.key === 'ArrowDown') { choice = (choice + 1) % n; e.preventDefault(); return }
      if (e.key === 'ArrowUp') { choice = (choice + n - 1) % n; e.preventDefault(); return }
      if (e.key === 'Enter' || e.key === 'Tab') { finish(found[choice]!.name); e.preventDefault(); return }
      if (e.key === 'Escape') { refused = typed; e.preventDefault(); e.stopPropagation(); return }
    }
    if (e.key === 'Enter' && !e.shiftKey && !e.altKey) { e.preventDefault(); void store.send(thread); look() }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); out() }
    else if (e.key === 'ArrowUp' && !text && !e.altKey) { e.preventDefault(); up() }
  }
</script>

<footer>
  {#if found.length}
    <div class="names floats" role="listbox" aria-label="Members">
      {#each found as m, i (idOf(m))}
        {const f = $derived(faceOf(chat, m))}
        <button class={{ chosen: i === choice }} role="option" aria-selected={i === choice} onpointerdown={e => e.preventDefault()} onclick={() => finish(m.name)}><img src={picture(f.icon, f.kind)} alt="" decoding="sync" /><b>{m.name}</b><span>{ownership(m)}</span></button>
      {/each}
    </div>
  {/if}
  {#if problem}<p class="problem" role="alert">{problem}</p>{/if}
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class={['field', { writing: store.watching, carries: files.has(place) }]} onclick={focus}>
    <Tray {place} {focus} />
    <Attach {place} />
    <textarea bind:this={field} rows="1" placeholder={says} aria-label={says} value={text} oninput={() => { store.write(place, field!.value); look() }} onpaste={e => files.paste(place, e)} onkeydown={key} onkeyup={look} onclick={look} onblur={() => (typed = undefined)}></textarea>
    <button class="send" disabled={!text.trim() && !files.has(place)} onpointerdown={e => e.preventDefault()} onclick={() => store.send(thread)} aria-label="Send" title="Send"><Glyph name="send" size={16} /></button>
  </div>
  {#if thread}<label><input type="checkbox" checked={store.also.has(place)} onchange={e => { store.sendAlso(place, e.currentTarget.checked); focus() }} />Also send to chat</label>{/if}
</footer>

<style>
  footer { position: relative; padding: 4px var(--side) 16px; }
  .field { display: flex; flex-wrap: wrap; align-items: flex-end; gap: 0 8px; padding: 6px 8px; border-radius: var(--pill); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--outline), var(--page) 55%); cursor: text; }
  /* The line is only strong while someone writes here. */
  .writing:focus-within { box-shadow: inset 0 0 0 1px var(--outline); }
  textarea { flex: 1; min-width: 0; resize: none; font-size: var(--t-message); line-height: 1.45; padding: calc((30px - 1.45em) / 2) 0; user-select: text; -webkit-user-select: text; scrollbar-width: none; }
  .send { width: 30px; height: 30px; flex: none; display: grid; place-items: center; border-radius: calc(15px * var(--round)); background: var(--button); color: var(--on-button); }
  .send:disabled { background: var(--control); color: var(--secondary); }
  .send:active { transform: scale(0.96); }
  label { width: max-content; display: flex; align-items: center; gap: 7px; margin: 8px 0 -4px 4px; font-size: var(--t-second); }
  input { appearance: none; width: 15px; height: 15px; margin: 0; display: grid; place-items: center; border-radius: calc(4px * var(--round)); box-shadow: inset 0 0 0 1px var(--outline); }
  input:checked { background: var(--button); box-shadow: none; }
  input:checked::after { content: ''; width: 4px; height: 8px; margin-top: -2px; border: solid var(--on-button); border-width: 0 1.5px 1.5px 0; transform: rotate(45deg); }
  .problem { padding: 0 4px 6px; font-size: var(--t-second); color: var(--alert); }
  .names { position: absolute; z-index: 4; left: var(--side); bottom: calc(100% + 4px); width: min(320px, 100% - 2 * var(--side)); padding: 4px; }
  .names button { width: 100%; height: 32px; display: flex; align-items: center; gap: 8px; padding: 0 8px; border-radius: var(--item); }
  .names img { width: 22px; height: 22px; } .names b { font-weight: 500; } .names span { font-size: var(--t-second); color: var(--secondary); }
</style>
