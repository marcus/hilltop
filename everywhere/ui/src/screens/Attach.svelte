<script lang="ts">
  import { files } from '../lib/files.svelte'
  import { phone } from '../lib/phone'
  import { store } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'

  /** Opens the file browser. */
  let { place }: { place: string } = $props()
  function choose(e: MouseEvent) {
    e.stopPropagation()
    if (!phone) { files.choose(place); return }
    store.menu = { x: e.clientX, y: e.clientY, items: ['Photos', 'Camera', 'Files'].map(name => ({
      name, go: () => files.choose(place, name),
    })) }
  }
</script>

<button onmousedown={e => e.preventDefault()} onclick={choose} aria-label="Attach Files" title="Attach Files"><Glyph name="plus" size={phone ? 24 : 16} /></button>

<style>
  button { width: 28px; height: 28px; flex: none; display: grid; place-items: center; border-radius: calc(14px * var(--round)); background: var(--control); color: var(--ink); }
  button:hover { background: color-mix(in srgb, var(--control), var(--ink) 8%); }
  :global(.phone) button { width: 48px; height: 48px; background: none; color: var(--secondary); }
  button:active { transform: scale(0.96); }
</style>
