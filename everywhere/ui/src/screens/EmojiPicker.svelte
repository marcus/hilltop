<script lang="ts">
  import { find, toned, type Emoji, type Group } from '../lib/emoji'
  import { photoAt } from '../lib/icons'
  import { phone } from '../lib/phone'
  import { stays } from '../lib/press'
  import { reactions } from '../lib/reactions.svelte'
  import { store } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'

  /** Every emoji, by kind or by name. The keyboard stays in the field, and the arrows choose. */
  let wide = $state(0)
  const across = $derived(phone ? Math.max(7, Math.floor(wide / 52)) : 8)
  let groups = $state.raw<Group[]>([]), typed = $state('')
  void import('../lib/emoji.json').then(m => (groups = m.default as unknown as Group[]))

  interface Shown { emoji: string; name: string; picture?: string }
  interface Row { top: number; tall: number; name?: string; list: Shown[] }
  const plain = (s: string) => s.replace(/[\ufe0f\u{1f3fb}-\u{1f3ff}]/gu, '')
  const names = $derived(new Map(groups.flatMap(g => g.list.map(e => [plain(e[0]), e[1]] as const))))
  const look = (e: Emoji): Shown => ({ emoji: e[3] ? toned(e[0], store.tone) : e[0], name: e[1] })
  const art = $derived((store.selected?.art ?? []).map(a => ({ emoji: ':' + a.id, name: a.name, picture: a.picture })))
  const kinds = $derived(typed.trim() ? [{ name: '', list: [...art.filter(a => a.name.toLowerCase().includes(typed.trim().toLowerCase())), ...find(groups, typed).map(look)] }] : [
    ...(art.length ? [{ name: 'Group Reactions', list: art }] : []),
    ...(store.emoji.length && groups.length ? [{ name: 'Recent', list: store.emoji.map(emoji => ({ emoji, name: names.get(plain(emoji)) ?? '' })) }] : []),
    ...groups.map(g => ({ name: g.name, list: g.list.map(look) })),
  ])

  // Two thousand buttons would take a moment. Only the rows you can see are there.
  let list = $state<HTMLElement>(), high = $state(0), down = $state(0)
  const cell = $derived(Math.floor(wide / across)), heading = $derived(Math.round(28 * Math.max(1, cell / 37)))
  const rows = $derived.by(() => {
    const out: Row[] = []
    let top = 0
    for (const k of kinds) {
      if (k.name) { out.push({ top, tall: heading, name: k.name, list: [] }); top += heading }
      for (let i = 0; i < k.list.length; i += across) { out.push({ top, tall: cell, list: k.list.slice(i, i + across) }); top += cell }
    }
    return out
  })
  const whole = $derived(rows.length ? rows.at(-1)!.top + rows.at(-1)!.tall : 0)
  const seen = $derived(rows.flatMap((r, i) => r.top + r.tall > down - cell && r.top < down + high + cell ? [{ ...r, i }] : []))
  const here = $derived(rows.findLast(r => r.name && r.top <= down + 4)?.name)

  let row = $state(-1), col = $state(0)
  const chosen = $derived(rows[row]?.list[col])
  // What is found first is what Enter takes.
  $effect(() => { if (typed.trim() && rows.length) { row = 0; col = 0 } else row = -1; list?.scrollTo(0, 0) })
  function go(to: number, at: number) {
    row = to; col = Math.min(at, rows[to]!.list.length - 1)
    const r = rows[to]!, above = rows[to - 1]?.name ? heading : 0
    if (r.top - above < list!.scrollTop) list!.scrollTop = r.top - above; else if (r.top + r.tall > list!.scrollTop + high) list!.scrollTop = r.top + r.tall - high
  }
  function key(e: KeyboardEvent) {
    if (e.isComposing || e.keyCode === 229 || e.ctrlKey || e.altKey) return
    const next = (from: number, by: number) => { let i = from + by; while (rows[i] && !rows[i]!.list.length) i += by; return rows[i] ? i : -1 }
    if (e.key === 'Enter') { if (chosen) take(chosen) }
    else if (row < 0 && ['ArrowDown', 'ArrowRight'].includes(e.key)) { const first = rows.findIndex(r => r.list.length && r.top >= down - 4); if (first >= 0) go(first, 0) }
    else if (row < 0) return
    else if (e.key === 'ArrowDown') { const i = next(row, 1); if (i >= 0) go(i, col) }
    else if (e.key === 'ArrowUp') { const i = next(row, -1); if (i >= 0) go(i, col); else if (!typed) row = -1 }
    else if (e.key === 'ArrowRight') { if (col + 1 < rows[row]!.list.length) go(row, col + 1); else { const i = next(row, 1); if (i >= 0) go(i, 0) } }
    else if (e.key === 'ArrowLeft') { if (col) go(row, col - 1); else { const i = next(row, -1); if (i >= 0) go(i, across) } }
    else return
    e.preventDefault()
  }
  function take(e: Shown) { const on = list?.querySelector('.chosen'); if (!e.picture) reactions.used(e.emoji); reactions.chose(e.emoji, on) }
  const put = (el: HTMLElement) => { if (!phone) el.focus({ preventScroll: true }) }

  const tones = ['Yellow', 'Light', 'Medium Light', 'Medium', 'Medium Dark', 'Dark']
  function choose(e: MouseEvent) {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect()
    store.menu = { x: r.right - 168, y: r.bottom + 4, items: tones.map((name, i) => ({ name: `${toned('✋', i)}  ${name}`, on: i === store.tone, go: () => { store.tone = i; store.keep() } })) }
  }
</script>

<div class="top">
  <label><Glyph name="search" size={16} /><input bind:value={typed} {@attach put} onkeydown={key} role="combobox" aria-expanded="true" aria-controls="emoji" aria-activedescendant={chosen ? 'emoji-chosen' : undefined} aria-label="Search Emoji" placeholder="Search Emoji" spellcheck="false" autocomplete="off" /></label>
  <button class="tone" title="Skin Tone" aria-label="Skin Tone, {tones[store.tone]}" aria-haspopup="menu" onclick={choose}>{toned('✋', store.tone)}</button>
</div>
<div class="list" id="emoji" role="listbox" aria-label="Emoji" tabindex="-1" bind:this={list} bind:clientWidth={wide} bind:clientHeight={high} onscroll={() => (down = list!.scrollTop)}>
  <div style:height="{whole}px">
    {#each seen as r (r.i)}
      <div class="row" role="presentation" style:top="{r.top}px" style:height="{r.tall}px">
        {#if r.name}<h3>{r.name}</h3>{/if}
        {#each r.list as e, c}
          <button class={{ chosen: r.i === row && c === col }} id={r.i === row && c === col ? 'emoji-chosen' : undefined} role="option" aria-selected={r.i === row && c === col} tabindex="-1" title={e.name} aria-label={e.name} style:width="{cell}px" onmousedown={stays} onpointermove={() => { if (!phone) { row = r.i; col = c } }} onclick={() => take(e)}>{#if e.picture}<img src={photoAt(e.picture)} alt="" />{:else}{e.emoji}{/if}</button>
        {/each}
      </div>
    {/each}
  </div>
  {#if typed.trim() && groups.length && !rows.length}<p>Nothing by that name</p>{/if}
</div>
<div class="kinds" role="toolbar" aria-label="Kinds of Emoji">
  {#each typed.trim() ? groups : kinds as k (k.name)}
    <button class={{ on: !typed.trim() && k.name === here }} title={k.name} aria-label={k.name} onmousedown={stays} onclick={() => { typed = ''; requestAnimationFrame(() => { list!.scrollTop = rows.find(r => r.name === k.name)?.top ?? 0 }) }}>
      {#if k.name === 'Group Reactions'}<Glyph name="smile" size={16} />{:else if k.name === 'Recent'}<Glyph name="clock" size={16} />{:else}<span>{marks[k.name]}</span>{/if}
    </button>
  {/each}
</div>

<script lang="ts" module>
  const marks: Record<string, string> = { Smileys: '😀', People: '👋', 'Animals and Nature': '🐻', 'Food and Drink': '🍎', 'Travel and Places': '🚗', Activities: '⚽', Objects: '💡', Symbols: '❤️', Flags: '🏁' }
</script>

<style>
  .top { display: flex; align-items: center; gap: 4px; padding: 8px; }
  label { flex: 1; min-width: 0; height: calc(32px * var(--chrome)); display: flex; align-items: center; gap: 8px; padding: 0 12px; color: var(--secondary); background: var(--control); border-radius: var(--pill); cursor: text; }
  input { flex: 1; min-width: 0; color: var(--ink); user-select: text; -webkit-user-select: text; }
  .tone { width: calc(32px * var(--chrome)); height: calc(32px * var(--chrome)); display: grid; place-items: center; font-size: calc(18px * var(--chrome)); border-radius: var(--pill); } .tone:hover { background: var(--control); }
  .list { position: relative; height: min(calc(296px * var(--chrome)), 50vh); margin: 0 8px; overflow-y: auto; scrollbar-width: none; }
  .list > div { position: relative; }
  .row { position: absolute; inset: 0 0 auto; display: flex; }
  h3 { align-self: end; padding: 0 4px 5px; font-size: var(--t-second); font-weight: 500; color: var(--secondary); }
  img { width: 80%; aspect-ratio: 1; border-radius: calc(28% * var(--round)); }
  .row button { height: 100%; display: grid; place-items: center; font-size: calc(22px * var(--chrome)); line-height: 1; }
  p { position: absolute; inset: 0; display: grid; place-items: center; color: var(--secondary); }
  .kinds { display: flex; padding: 6px 8px; border-top: 1px solid var(--divider); }
  .kinds button { flex: 1; height: calc(28px * var(--chrome)); display: grid; place-items: center; font-size: var(--t-control); color: var(--secondary); }
  .kinds button:hover, .kinds .on { background: var(--control); }
  :global(.phone) .top { padding: 16px 12px 8px; } :global(.phone) :is(label, .tone) { height: 48px; } :global(.phone) .tone { width: 48px; font-size: 26px; } :global(.phone) label { padding: 0 16px; }
  :global(.phone) .list { height: min(440px, 52vh); } :global(.phone) .row button { font-size: 30px; } :global(.phone) .kinds { padding: 4px 4px 0; } :global(.phone) .kinds button { height: 48px; } :global(.phone) .kinds span { font-size: 20px; }
</style>
