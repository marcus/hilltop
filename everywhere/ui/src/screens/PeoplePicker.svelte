<script lang="ts">
  import { whose } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import type { Chat, Member } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** Whom something is for, as in Messages: selected pills, a field to filter, and everyone you can still pick underneath. */
  let {
    people, room, picked, label = 'To', placeholder, refusal = () => undefined, rows = 5,
    onpick, onsubmit,
  }: {
    people: Member[]; room: Chat; picked: string[]; label?: string; placeholder: string
    refusal?: (m: Member) => string | undefined; rows?: number
    onpick: (next: string[]) => void; onsubmit?: () => void
  } = $props()

  let query = $state(''), choice = $state(0), input = $state<HTMLInputElement>()
  const trimmed = $derived(query.trim().toLowerCase())
  const chosen = $derived(picked.map(id => people.find(m => idOf(m) === id)).filter((m): m is Member => !!m))
  const found = $derived.by(() => {
    const all = people.filter(m => !picked.includes(idOf(m)) && (!trimmed || m.name.toLowerCase().includes(trimmed)))
    return [...all.filter(m => !refusal(m)), ...all.filter(m => !!refusal(m))]
  })
  const selectable = $derived(found.filter(m => !refusal(m)))
  $effect(() => { void query; choice = 0 })

  function add(m: Member) {
    if (refusal(m)) return
    onpick([...picked, idOf(m)])
    query = ''
    input?.focus()
  }
  function remove(id: string) {
    onpick(picked.filter(o => o !== id))
    input?.focus()
  }
  function key(e: KeyboardEvent) {
    if (e.isComposing || e.ctrlKey || e.altKey || e.metaKey) return
    if (e.key === 'ArrowDown' && selectable.length) { choice = Math.min(choice + 1, selectable.length - 1); e.preventDefault() }
    else if (e.key === 'ArrowUp' && selectable.length) { choice = Math.max(choice - 1, 0); e.preventDefault() }
    else if (e.key === 'Enter') {
      e.preventDefault()
      if (!trimmed) onsubmit?.()
      else if (selectable[choice]) add(selectable[choice]!)
    } else if (e.key === 'Backspace' && !query && picked.length) {
      e.preventDefault()
      onpick(picked.slice(0, -1))
    }
  }
</script>

<div class="picker">
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="line-row" onclick={e => { if (e.target === e.currentTarget) input?.focus() }}>
    <span class="label" aria-hidden="true">{label}</span>
    <div class="wrap">
      {#each chosen as m (idOf(m))}
        {const f = $derived(faceOf(room, m))}
        <button type="button" class="pill" onclick={() => remove(idOf(m))} title="Remove {m.name}" aria-label="Remove {m.label}">
          <img src={picture(f.icon, f.kind, f.photo, store.dark)} alt="" />
          <span class="line">{m.name}</span>
          <Glyph name="close" size={11} />
        </button>
      {/each}
      <input bind:this={input} bind:value={query} onkeydown={key} {placeholder} aria-label="Name of someone" spellcheck="false" autocomplete="off" />
    </div>
  </div>
  {#if found.length}
    <div class="list" style:--max="{(rows + 0.5) * 36}px" role="listbox" aria-label="People">
      {#each found as m, i (idOf(m))}
        {const why = $derived(refusal(m))}{const f = $derived(faceOf(room, m))}{const about = $derived(why ?? whose(m))}
        <button type="button" class={['option', { chosen: !why && !!trimmed && i === choice, off: !!why }]} disabled={!!why} role="option" aria-selected={!why && !!trimmed && i === choice} onclick={() => add(m)}>
          <span class="who"><img src={picture(f.icon, f.kind, f.photo, store.dark)} alt="" /><b class="line">{m.name}</b></span>
          {#if about}<span class="about line">{about}</span>{/if}
        </button>
      {/each}
    </div>
  {/if}
</div>

<style>
  .picker { display: grid; }
  .line-row { display: flex; align-items: flex-start; gap: 8px; padding: 8px 0; min-height: 42px; border-bottom: 1px solid var(--divider); cursor: text; }
  .label { flex: none; min-height: 26px; display: flex; align-items: center; color: var(--secondary); }
  .wrap { flex: 1; min-width: 0; display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .pill { display: inline-flex; align-items: center; gap: 6px; max-width: 100%; height: 26px; padding: 0 10px 0 4px; border-radius: var(--pill); background: var(--control); font-weight: 500; color: var(--ink); }
  .pill:hover { background: color-mix(in srgb, var(--control), var(--ink) 8%); }
  .pill img { width: 18px; height: 18px; flex: none; }
  .pill > :global(svg) { color: var(--secondary); }
  input { flex: 1 1 96px; min-width: 96px; height: 26px; color: var(--ink); user-select: text; -webkit-user-select: text; }
  .list { display: grid; padding: 6px 0; margin: 0 -8px; max-height: var(--max); overflow-y: auto; }
  .option { display: flex; align-items: center; gap: 10px; min-height: 36px; padding: 0 8px; border-radius: var(--item); text-align: left; }
  .option:not(:disabled, .chosen):hover { background: var(--hover); }
  .who { display: flex; align-items: center; gap: 10px; min-width: 0; }
  .who img { width: 24px; height: 24px; flex: none; }
  .who b { font-weight: 400; color: var(--ink); }
  .off .who { opacity: 0.45; }
  .about { font-size: var(--t-second); color: var(--secondary); }
  :global(.phone) .line-row { min-height: 56px; padding: 4px 0; } :global(.phone) .label { min-height: 48px; } :global(.phone) input { height: 48px; } :global(.phone) .pill { height: 40px; padding: 0 14px 0 6px; } :global(.phone) .pill img { width: 28px; height: 28px; }
  :global(.phone) .option { min-height: 56px; gap: 12px; } :global(.phone) .who img { width: 40px; height: 40px; } :global(.phone) .list { max-height: calc(var(--max) * 1.5); }
</style>
