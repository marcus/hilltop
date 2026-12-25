<script lang="ts">
  /** How far something is, once it has taken long enough to wonder. */
  let { done, after = 600 }: { done?: number; after?: number } = $props()
  let slow = $state(false)
  $effect(() => { const t = setTimeout(() => (slow = true), after); return () => clearTimeout(t) })
  const round = 2 * Math.PI * 8.5
</script>

{#if slow}
  <span aria-hidden="true">
    <svg viewBox="0 0 28 28" class={{ turns: done === undefined }}>
      <circle cx="14" cy="14" r="8.5" /><circle class="part" cx="14" cy="14" r="8.5" transform="rotate(-90 14 14)" style:stroke-dasharray="{Math.max(done ?? 0.25, 0.03) * round} {round}" />
    </svg>
  </span>
{/if}

<style>
  span { display: block; width: 28px; height: 28px; border-radius: 50%; background: color-mix(in srgb, var(--page), transparent 8%); }
  svg { display: block; } circle { fill: none; stroke: var(--divider); stroke-width: 2.5; }
  .part { stroke: var(--accent); stroke-linecap: round; transition: stroke-dasharray 0.15s linear; }
  .turns { animation: turn 0.9s linear infinite; } @keyframes turn { to { transform: rotate(360deg); } }
</style>
