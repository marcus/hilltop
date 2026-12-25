<script lang="ts">
  import { qr } from '../lib/qr'

  // Black on white in the dark too, with the white around it that a camera needs. Every square is a whole number of points.
  let { text }: { text: string } = $props()
  const grid = $derived(qr(text)), size = $derived((grid?.length ?? 0) * Math.max(3, Math.round(188 / (grid?.length ?? 1))))
  const d = $derived(grid?.flatMap((row, y) => row.flatMap((dark, x) => dark ? `M${x} ${y}h1v1h-1z` : [])).join(''))
</script>

{#if grid}<div role="img" aria-label="QR pairing code" class="picture"><svg viewBox="0 0 {grid.length} {grid.length}" width={size} height={size} shape-rendering="crispEdges"><path {d} fill="#000" /></svg></div>{/if}

<style>
  .picture { padding: 20px; border-radius: var(--row); background: #fff; box-shadow: 0 0 0 1px color-mix(in srgb, transparent, var(--outline) 25%); }
  svg { display: block; }
</style>
