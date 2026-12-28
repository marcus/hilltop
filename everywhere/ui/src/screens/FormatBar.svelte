<script lang="ts">
  import { formats } from '../lib/formats'
  import { phone } from '../lib/phone'
  import { stays } from '../lib/press'
  import { store } from '../lib/store.svelte'
  import type { Format } from '../lib/typing'
  import Glyph from './Glyph.svelte'

  /** One plain row of buttons under what you're writing. The narrower it gets, the more of them move into a menu. */
  let { on, apply }: { on: Set<Format>; apply: (f: Format) => void } = $props()
  let width = $state(270)
  // 28 points for each.
  const shown = $derived<Format[]>(phone || width >= 270 ? formats.map(f => f.of) : width >= 168 ? ['bold', 'italic', 'strikethrough', 'link', 'code'] : width >= 112 ? ['bold', 'italic', 'link'] : width >= 56 ? ['bold'] : [])
  const rest = $derived(formats.filter(f => !shown.includes(f.of))), lit = $derived(rest.find(f => on.has(f.of)))
  function more(e: MouseEvent) {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect()
    store.menu = { x: r.left, y: r.top - 4, items: rest.map((f, i) => ({ name: f.name, key: f.key, on: on.has(f.of), line: i > 0 && (f.of === 'bullets' || f.of === 'code'), go: () => apply(f.of) })) }
  }
</script>

<div class="bar" role="toolbar" aria-label="Formatting" bind:clientWidth={width}>
  {#each formats.filter(f => shown.includes(f.of)) as f (f.of)}
    {#if !rest.length && (f.of === 'bullets' || f.of === 'code')}<hr />{/if}
    <button class={{ on: on.has(f.of) }} aria-pressed={on.has(f.of)} aria-label={f.name} title={phone ? undefined : `${f.name} (${f.key})`} onmousedown={stays} onclick={() => apply(f.of)}><Glyph name={f.icon} size={phone ? 20 : 16} /></button>
  {/each}
  {#if rest.length}<button class={{ on: lit }} aria-label="More Formatting" aria-haspopup="menu" title="More Formatting" onmousedown={stays} onclick={more}><Glyph name={lit?.icon ?? 'more'} size={16} /></button>{/if}
</div>

<style>
  .bar { flex: 0 1 270px; min-width: 28px; height: 28px; display: flex; overflow: hidden; border-radius: var(--pill); }
  button { width: 28px; height: 28px; flex: none; display: grid; place-items: center; color: var(--secondary); border-radius: calc(14px * var(--round)); }
  button:hover { background: color-mix(in srgb, var(--control), transparent 30%); }
  button.on { color: var(--selection-accent); background: var(--selection); }
  button:focus-visible { outline-offset: -2px; }
  /* All of them on a phone, in a row that can be moved along. */
  :global(.phone) .bar { flex: none; height: 48px; padding: 0 6px; overflow-x: auto; scrollbar-width: none; border-radius: 0; mask-image: linear-gradient(90deg, transparent, #000 10px calc(100% - 24px), transparent); touch-action: pan-x; }
  :global(.phone) button { flex: 1 0 44px; height: 48px; border-radius: 0; background: none; } :global(.phone) button.on { background: radial-gradient(circle, var(--selection) 18px, transparent 19px); } :global(.phone) hr { margin: 16px 2px; }
  hr { flex: none; width: 1px; height: 16px; margin: 6px 4px; border: 0; background: color-mix(in srgb, var(--outline), transparent 55%); }
</style>
