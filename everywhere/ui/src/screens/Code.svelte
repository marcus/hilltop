<script lang="ts">
  import { changes, colored, isDiff } from '../lib/code'
  import { copy } from '../lib/hilltop'
  import { store } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'

  let { id, code, language, opening }: { id: string; code: string; language: string; opening: () => void } = $props()
  // Folding has to save more than a few lines.
  const most = 30, first = 20
  let copied = $state(false)
  const lines = $derived(code.split('\n')), folds = $derived(lines.length > most && !store.opened.has(id))
  const shown = $derived(folds ? lines.slice(0, first).join('\n') : code)
  const diff = $derived(isDiff(code, language) ? changes(shown) : undefined)

  async function take() { await copy(code); copied = true; setTimeout(() => (copied = false), 1500) }
</script>

<div class="block">
  <!-- svelte-ignore a11y_no_noninteractive_tabindex -->
  <pre class={{ folds, diff }}>{#if diff}{#each diff as { kind, line }}<span class={kind}>{#if kind === 'added' || kind === 'removed'}<b>{line[0]}</b>{line.slice(1)}{:else}{line || ' '}{/if}</span>{/each}{:else}{#each colored(shown, language) as p}{#if p.kind}<span class={p.kind}>{p.text}</span>{:else}{p.text}{/if}{/each}{/if}</pre>
  {#if folds}<button class="all" onclick={() => { opening(); store.opened.add(id) }}><b>Show All</b> <span>{lines.length} lines</span></button>{/if}
  <button class={['copy', { copied }]} onclick={take} aria-label={copied ? 'Copied' : 'Copy Code'} title={copied ? 'Copied' : 'Copy Code'}><Glyph name={copied ? 'check' : 'copy'} size={15} /></button>
</div>

<style>
  .block { position: relative; background: var(--code); border-radius: var(--block); overflow: hidden; }
  pre { font-size: var(--t-code); line-height: 1.4; padding: 9px 14px; overflow-x: auto; scrollbar-width: none; tab-size: 4; user-select: text; -webkit-user-select: text; cursor: text; }
  .folds { padding-bottom: 0; overflow-y: hidden; mask-image: linear-gradient(#000 calc(100% - 36px), rgb(0 0 0 / 0.15)); }
  .comment { color: var(--secondary); } .string { color: var(--code-string); } .number { color: var(--code-number); } .word { color: var(--code-word); }
  /* The color of a line runs from edge to edge, however far the words go. */
  .diff { display: grid; min-width: 100%; padding-left: 0; padding-right: 0; }
  .diff span { padding: 0 14px; white-space: pre; }
  .added { background: var(--code-added); } .added b { color: var(--code-string); }
  .removed { background: var(--code-removed); color: var(--secondary); } .removed b { color: var(--code-number); }
  .about { color: var(--secondary); }
  .all { width: 100%; height: 34px; padding: 0 14px; border-radius: 0; color: var(--secondary); font-size: var(--t-detail); }
  .all b { font-size: var(--t-control); font-weight: 500; color: var(--accent); margin-right: 6px; }
  .all:focus-visible { outline-offset: -2px; }
  .copy { position: absolute; top: 3px; right: 3px; width: 28px; height: 28px; display: grid; place-items: center; background: var(--code); color: var(--secondary); border-radius: var(--pill); opacity: 0; }
  :global(.phone) pre { padding-right: 52px; user-select: none; -webkit-user-select: none; touch-action: pan-x pan-y; } :global(.phone) .copy { opacity: 1; top: 0; right: 0; width: 44px; height: 44px; } :global(.phone) .all { height: 48px; }
  .block:hover .copy, .copy:focus-visible, .copied { opacity: 1; }
</style>
