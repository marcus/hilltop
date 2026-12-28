<script lang="ts">
  import type { Marker } from '../lib/marker'
  import { colors, inkOf, titled, tools, widths, type Color, type Tool, type Width } from '../lib/marks'
  import { stays } from '../lib/press'
  import Glyph from './Glyph.svelte'

  // The tools, and one well for color and width. It floats over the picture. In a narrow window it has two rows, as on an iPhone.
  let { marker, beat, narrow, inks = $bindable(), done }: { marker: Marker; beat: number; narrow: boolean; inks: boolean; done: () => void } = $props()
  const now = $derived.by(() => { void beat; const { tool, shape, color, width, canUndo, isDrawing } = marker; return { tool, shape, color, width, canUndo, isDrawing } })
  // Chosen, so they step aside for the drawing.
  $effect(() => { if (now.isDrawing) inks = false })
  const glyph = (t: Tool) => t === 'shape' ? now.shape : t === 'text' ? 'letters' : t, dots = [6, 11, 17]
</script>

{#snippet kinds()}{#each tools as t (t)}
  <button class={['cell', { chosen: now.tool === t }]} aria-pressed={now.tool === t} aria-label={t === 'shape' ? `Shape, ${titled(now.shape)}` : titled(t)} title="{titled(t)} ({t[0]!.toUpperCase()})" onmousedown={stays} onclick={() => marker.pick(t)}><Glyph name={glyph(t)} size={19} /></button>
{/each}{/snippet}
{#snippet swatch(c: Color, size: number)}<i class={['dot', { edged: c === 'white' || c === 'black' }]} style:background={inkOf[c]} style:width="{size}px" style:height="{size}px"></i>{/snippet}
{#snippet shades()}{#each colors as c, i (c)}
  <button class={['cell', 'ink', { on: now.color === c }]} aria-pressed={now.color === c} aria-label={titled(c)} title="{titled(c)} ({i + 1})" onmousedown={stays} onclick={() => (marker.color = c)}>{@render swatch(c, 18)}</button>
{/each}{/snippet}
{#snippet lines()}{#each widths as w, i (w)}
  <button class={['cell', 'ink', { on: now.width === i }]} aria-pressed={now.width === i} aria-label={w} title={w + ['  ([)', '', '  (])'][i]} onmousedown={stays} onclick={() => (marker.width = i as Width)}><i class="dot" style:background="var(--ink)" style:width="{dots[i]}px" style:height="{dots[i]}px"></i></button>
{/each}{/snippet}
{#snippet well()}<button class={['cell', 'well', { on: inks }]} aria-expanded={inks} aria-label="Color and Width, {titled(now.color)}, {widths[now.width]}" title="Color and Width" onmousedown={stays} onclick={() => (inks = !inks)}>{@render swatch(now.color, dots[now.width]!)}</button>{/snippet}
{#snippet undo()}<button class="cell" aria-label="Undo" title="Undo (Ctrl Z)" disabled={!now.canUndo} onmousedown={stays} onclick={() => marker.undo()}><Glyph name="undo" size={19} /></button>{/snippet}
{#snippet end()}<button class="act first" title="Done (Enter)" onmousedown={stays} onclick={done}>Done</button>{/snippet}

<div class={['bar', { narrow }]} role="toolbar" aria-label="Mark Up">
  {#if narrow}
    <div class="row apart">
      <div class="glass">{@render undo()}</div>
      {#if inks}<div class="glass come">{@render lines()}</div>{/if}
      {@render end()}
    </div>
    <!-- The colors take the place of the tools, so nothing under the thumb moves. -->
    <div class="glass wide">{#if inks}<div class="row come apart">{@render shades()}</div>{:else}<div class="row come apart">{@render kinds()}</div>{/if}{@render well()}</div>
  {:else}
    <div class="glass tall">
      {#if inks}<div class="row come middle">{@render shades()}<span class="gap"></span>{@render lines()}</div>{/if}
      <div class="row">{@render kinds()}<span class="space"></span>{@render well()}{@render undo()}<span class="space"></span>{@render end()}</div>
    </div>
  {/if}
</div>

<style>
  /* It keeps its size with large text. */
  .bar { --chrome: 1; font-size: 13px; pointer-events: auto; }
  .narrow { width: 100%; max-width: 420px; display: grid; gap: 10px; }
  .glass { display: flex; padding: 6px; border-radius: calc(24px * var(--round)); background: var(--field); box-shadow: 0 0 0 1px color-mix(in srgb, var(--outline), transparent 65%), 0 4px 16px rgb(0 0 0 / 0.18); }
  .narrow .glass { padding: 4px; } .tall { display: grid; gap: 2px; }
  .row { display: flex; align-items: center; gap: 2px; } .narrow .row { gap: 0; } .middle { justify-content: center; gap: 0; } .apart { flex: 1; justify-content: space-between; }
  .cell { width: 36px; height: 36px; flex: none; display: grid; place-items: center; border-radius: var(--pill); } .cell:not(:disabled):not(.chosen):not(.ink):not(.well):hover { background: var(--control); }
  .cell:active { transform: scale(0.94); } .cell:disabled { color: color-mix(in srgb, var(--secondary), transparent 40%); } .chosen { color: var(--accent); }
  .dot { display: block; border-radius: 50%; } .edged { box-shadow: 0 0 0 1px var(--outline); }
  .ink, .well { position: relative; } .ink.on::after, .well::after { content: ''; position: absolute; inset: 5px; border-radius: 50%; border: 2px solid var(--accent); }
  .well::after { border: 1.5px solid var(--outline); } .well.on::after { border: 2px solid var(--accent); }
  .space { width: 6px; } .gap { width: 16px; } .act { height: 36px; min-height: 36px; padding: 0 16px; }
  .come { animation: come var(--quick) ease-out; } @keyframes come { from { opacity: 0; } }
  :global(.phone) .cell { height: 48px; width: 48px; } :global(.phone) .narrow { justify-self: center; } :global(.phone) .narrow .cell { flex: 1 1 36px; min-width: 0; } :global(.phone) .narrow :is(.wide, .row) { min-width: 0; grid-template-columns: minmax(0, 1fr); } :global(.phone) .narrow .well { flex: none; } :global(.phone) .narrow .apart:first-child .glass .cell { flex: none; width: 48px; } :global(.phone) .act { height: 48px; min-height: 48px; font-size: 16px; } :global(.phone) :is(.ink.on, .well)::after { inset: auto; width: 32px; height: 32px; }
  :global(.phone) .glass { --round: 1.2; }
</style>
