<script lang="ts">
  import type { Snippet } from 'svelte'
  import { blocks, mostCells, mostPieces } from '../lib/markdown'
  import { piecesOf, type Piece, type Placed } from '../lib/questions'
  import { store } from '../lib/store.svelte'
  import Code from './Code.svelte'
  import Words from './Words.svelte'

  /** What someone wrote, laid out. `placed` draws the pictures among it, where there can be some. */
  let { id, text: all, names, opening, placed }: { id: string; text: string; names: string[]; opening: () => void; placed?: Snippet<[Placed[]]> } = $props()

  // Nobody reads a hundred pages in a chat. The start is there, and the rest when it's asked for.
  const long = $derived(all.length > 20_000 && !store.opened.has(id))
  const text = $derived(long ? all.slice(0, 4000) : all)
  const parts = $derived<Piece[]>(placed ? piecesOf(text) : blocks(text).map((block, at) => ({ at, block })))
  const huge = $derived(parts.reduce((n, { block: b }) => n + (b?.kind === 'list' ? b.items.length : b?.kind === 'table' ? Math.min(b.header.length * (b.rows.length + 1), mostCells) : 1), 0) > mostPieces)
</script>

{#if huge}<p class="huge">{text}</p>
{:else}
  {#each parts as { block: b, at, placed: pictures }}
    {#if !b}{@render placed?.(pictures!)}
    {:else if b.kind === 'paragraph'}<p><Words text={b.text} {names} /></p>
    {:else if b.kind === 'heading'}<h3><Words text={b.text} {names} /></h3>
    {:else if b.kind === 'quote'}<blockquote><span aria-hidden="true">“</span><Words text={b.text} {names} /></blockquote>
    {:else if b.kind === 'list'}
      <ul style:--mark="{Math.max(...b.items.map(i => i.marker.length)) * 0.68}em">
        {#each b.items as item}<li style:--deep={item.depth}><span class="marker">{item.marker}</span><Words text={item.text} {names} /></li>{/each}
      </ul>
    {:else if b.kind === 'code'}<Code id="{id}/{at}" code={b.code} language={b.language} {opening} />
    {:else if b.header.length * (b.rows.length + 1) > mostCells}<Code id="{id}/{at}" code={[b.header, ...b.rows].map(r => r.join('  ')).join('\n')} language="text" {opening} />
    {:else}
      <div class="table"><table>
        <thead><tr>{#each b.header as cell, i}<th style:text-align={b.edges[i]}><Words text={cell} {names} /></th>{/each}</tr></thead>
        <tbody>{#each b.rows as row}<tr>{#each row as cell, i}<td style:text-align={b.edges[i]}><Words text={cell} {names} /></td>{/each}</tr>{/each}</tbody>
      </table></div>
    {/if}
  {/each}
{/if}
{#if long}<button class="all" onclick={() => { opening(); store.opened.add(id) }}><b>Show All</b> {all.length.toLocaleString()} characters</button>{/if}

<style>
  .huge { white-space: pre-wrap; overflow-wrap: anywhere; }
  .all { justify-self: start; font-size: var(--t-detail); color: var(--secondary); } .all b { font-size: var(--t-control); font-weight: 500; color: var(--accent); margin-right: 6px; }
  h3 { font-size: var(--t-heading); font-weight: 600; }
  blockquote { display: flex; color: var(--secondary); }
  blockquote > span { width: 1.15em; flex: none; font-size: 1.3em; line-height: 1.1; font-weight: 600; margin-right: -0.25em; }
  ul { list-style: none; padding: 0; display: grid; gap: 4px; }
  li { display: flex; gap: 8px; padding-left: calc(var(--deep) * 1.2em); }
  .marker { color: var(--secondary); min-width: var(--mark); text-align: right; font-variant-numeric: tabular-nums; flex: none; }
  .table { overflow-x: auto; scrollbar-width: none; }
  table { border-collapse: collapse; }
  th { font-weight: 600; } th, td { padding: 6px 20px 6px 0; vertical-align: top; max-width: 320px; } td { border-top: 1px solid var(--divider); }
  :global(.phone) {
    /* It goes sideways before it breaks a word. */
    .table { touch-action: pan-x pan-y; } .table :global(*) { overflow-wrap: break-word; }
    .all { min-height: 48px; margin: -8px 0; padding: 0 4px; }
  }
</style>
