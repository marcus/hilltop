<script lang="ts">
  import { attachmentOf, sizeText, symbolOf } from '../lib/files'
  import { files } from '../lib/files.svelte'
  import { clean } from '../lib/markdown'
  import { isMarked, markup } from '../lib/markup.svelte'
  import { store } from '../lib/store.svelte'
  import type { WaitingFile } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import Wait from './Wait.svelte'

  /** What goes with the message being written, above its words. `focus` puts the keyboard back in the box. */
  let { place, focus }: { place: string; focus: () => void } = $props()
  const waiting = $derived(files.in(place)), adding = $derived((files.adding.get(place) ?? 0) > 0)
  // Only if a copy is slow, such as a large folder.
  let slow = $state(false)
  $effect(() => {
    if (!adding) { slow = false; return }
    const t = setTimeout(() => (slow = true), 400)
    return () => clearTimeout(t)
  })
  let row = $state<HTMLElement>()
  $effect(() => { void waiting.length; void slow; if (row) row.scrollLeft = row.scrollWidth })
  const wide = (f: WaitingFile) => `clamp(48px, calc(var(--tall) * ${f.width! / f.height!}), calc(var(--tall) * 2))`
  function remove(f: WaitingFile) { markup.takeOut(f, place); focus() }
  function menu(e: MouseEvent, f: WaitingFile) {
    e.preventDefault(); e.stopPropagation()
    store.menu = { x: e.clientX, y: e.clientY, items: [
      { name: 'Mark Up', go: () => markup.waiting(f, place) },
      ...(isMarked(f) ? [{ name: 'Remove Marks', go: () => void markup.removeMarks(f, place) }] : []),
      { name: 'Remove', line: true, alert: true, go: () => remove(f) },
    ] }
  }
</script>

{#if waiting.length || slow}
  <div class="tray" role="group" aria-label="Files to send" bind:this={row} onwheel={e => { if (!e.deltaX) row!.scrollLeft += e.deltaY }}>
    {#each waiting as f (f.id)}
      <div class="waits">
        <!-- It is one picture. While it's drawn on, its place here is empty. The pencil says that it can be pressed. -->
        {#if f.url}<button class={['picture', { away: markup.open?.file?.id === f.id }]} data-waits={f.id} aria-label="Mark Up {clean(f.name)}" title="Mark Up {clean(f.name)}" style:width={wide(f)} onclick={() => markup.waiting(f, place)} oncontextmenu={e => menu(e, f)}><img src={markup.stills.get(f.id) ?? f.url} alt="" decoding="sync" onerror={e => ((e.currentTarget as HTMLElement).hidden = true)} /></button><i class="pencil" aria-hidden="true"><Glyph name="pencil" size={11} /></i>
        {:else}<div class="file" title={clean(f.name)}><Glyph name={symbolOf(attachmentOf(f))} size={22} /><span><b class="line">{clean(f.name)}</b><small>{sizeText(f.size)}</small></span></div>{/if}
        {@render cross(`Remove ${clean(f.name)}`, 'Remove', () => remove(f))}
      </div>
    {/each}
    {#if slow}<div class="waits"><div class="adding" role="img" aria-label="Adding"><Wait after={0} /></div>{@render cross('Stop Adding', 'Stop Adding', () => { files.stopAdding(place); focus() })}</div>{/if}
  </div>
{/if}
{#snippet cross(label: string, title: string, press: () => void)}<button class="cross" aria-label={label} {title} onclick={e => { e.stopPropagation(); press() }}><i><svg viewBox="0 0 10 10" width="8" height="8"><path d="M1.500 1.500l7 7M8.500 1.500l-7 7" /></svg></i></button>{/snippet}

<style>
  /* More than fit run off under the edge of the box, not short of it. */
  .tray { --tall: max(64px, calc(44px * var(--chrome))); margin: 1px 1px 0; padding: 15px 15px 6px; display: flex; gap: 8px; overflow-x: auto; scrollbar-width: none; border-radius: calc(23px * var(--round)) calc(23px * var(--round)) 0 0; cursor: default; }
  .waits { position: relative; flex: none; height: var(--tall); animation: rise var(--quick) ease-out; }
  .picture, .file, .adding { height: 100%; overflow: hidden; border-radius: var(--row); background: var(--code); }
  .picture { display: block; position: relative; } .picture:active { transform: scale(0.97); } .picture img { width: 100%; height: 100%; object-fit: cover; }
  .picture::after { content: ''; position: absolute; inset: 0; border-radius: inherit; box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--ink), transparent 92%); }
  .file { display: flex; align-items: center; gap: 8px; padding: 0 16px 0 12px; color: var(--accent); }
  .file span { max-width: calc(var(--tall) * 140 / 64); display: grid; gap: 2px; } b { font-size: var(--t-second); font-weight: 500; color: var(--ink); } small { font-size: var(--t-detail); color: var(--secondary); }
  .adding { width: var(--tall); display: grid; place-items: center; }
  .away { opacity: 0; } .pencil { position: absolute; left: -4px; bottom: -4px; pointer-events: none; }
  .cross { position: absolute; top: -8px; right: -8px; padding: 4px; border-radius: 50%; }
  i { width: 18px; height: 18px; display: grid; place-items: center; border-radius: 50%; background: var(--secondary); color: var(--page); box-shadow: 0 0 0 1.5px var(--page); }
  .cross path { fill: none; stroke: currentColor; stroke-width: 2; stroke-linecap: round; }
  :global(.phone) .tray { --tall: 72px; } :global(.phone) .cross { top: -15px; right: -15px; width: 48px; height: 48px; padding: 0; display: grid; place-items: center; } :global(.phone) i { width: 22px; height: 22px; }
  @keyframes rise { from { opacity: 0; transform: translateY(7px); } }
</style>
