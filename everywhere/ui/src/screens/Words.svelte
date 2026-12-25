<script lang="ts">
  import { openLink } from '../lib/hilltop'
  import { shown } from '../lib/links'
  import { placesOf, words } from '../lib/markdown'

  let { text, names }: { text: string; names: string[] } = $props()
  const spans = $derived(words(text, names))
  const go = (e: MouseEvent, to: string) => { e.preventDefault(); void openLink(to) }
</script>

<!-- Everything is put in as text. Nothing anyone wrote becomes part of the page. -->
<span title={placesOf(spans) || undefined}>{#each spans as s}{#if s.link}<a class={{ b: s.bold, i: s.italic, s: s.strike, c: s.code }} href={s.link} title={shown(s.link) === s.text ? undefined : shown(s.link)} onclick={e => go(e, s.link!)} onauxclick={e => go(e, s.link!)} draggable="false">{s.text}</a>{:else if s.code}<code class={{ b: s.bold }}>{s.text}</code>{:else if s.mention || s.bold || s.italic || s.strike}<span class={{ m: s.mention, b: s.bold, i: s.italic, s: s.strike }}>{s.text}</span>{:else}{s.text}{/if}{/each}</span>

<style>
  span { white-space: pre-wrap; overflow-wrap: anywhere; }
  a { color: var(--accent); text-decoration: var(--link-line); cursor: pointer; }
  a:hover { text-decoration: underline; text-underline-offset: 2px; }
  .b, .m { font-weight: 600; }
  .m { color: var(--accent); }
  .i { font-style: italic; }
  .s { text-decoration: line-through; }
  code, .c { font-family: ui-monospace, monospace; font-size: var(--t-code); background: var(--code); border-radius: calc(4px * var(--round)); padding: 1px 3px; margin: 0 -1px; }
</style>
