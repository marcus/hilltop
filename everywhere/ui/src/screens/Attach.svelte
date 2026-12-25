<script lang="ts">
  import { files } from '../lib/files.svelte'
  import Glyph from './Glyph.svelte'

  /** Opens the file browser. */
  let { place }: { place: string } = $props()
</script>

<button onpointerdown={e => e.preventDefault()} onclick={e => { e.stopPropagation(); files.choose(place) }} aria-label="Attach Files" title="Attach Files"><Glyph name="plus" size={16} /></button>

<style>
  button { width: 30px; height: 30px; flex: none; display: grid; place-items: center; border-radius: calc(15px * var(--round)); background: var(--control); color: var(--ink); }
  button:hover { background: color-mix(in srgb, var(--control), var(--ink) 8%); }
  button:active { transform: scale(0.96); }
</style>
