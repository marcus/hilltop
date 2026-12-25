<script lang="ts">
  import type { Landing } from '../lib/store.svelte'

  /** The message you went to, from a search or from Chat Info. A soft tint for a moment, so your eye lands on it. All of a tall one would be all of the window, and say nothing, so there it's the part you were looking for. */
  let { landed }: { landed: Landing } = $props()
  // The row may be made a little later, so it takes only the time that is left.
  const late = $derived(performance.now() - (landed.at ?? 0))
</script>

<div style:top="{landed.part ? landed.part.top - 3 : -4}px" style:height={landed.part ? landed.part.height + 6 + 'px' : 'calc(100% + 8px)'} style:animation-delay="{1100 - late}ms" aria-hidden="true"></div>

<style>
  div { position: absolute; z-index: -1; left: -10px; right: -10px; background: var(--selection); border-radius: var(--row); opacity: 0; animation: leave 0.6s ease-out backwards; pointer-events: none; }
  @keyframes leave { from { opacity: 0.6; } }
  /* It says where you are, so with less motion it still shows, and is gone at once. */
  :global(.less-motion) div { animation: stays 1ms step-end 1.1s backwards !important; }
  @keyframes stays { from { opacity: 0.6; } }
</style>
