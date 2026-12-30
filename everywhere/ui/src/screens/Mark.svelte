<script lang="ts">
  /** The two bubbles from the icon, on the page itself. */
  let { dark = false }: { dark?: boolean } = $props()
  const id = $props.id()
  const colors = $derived(dark ? ['#5AAEF5', '#2F86E8', '#FFFFFF', '#DCEEFF'] : ['#9AD3FF', '#6DB8FB', '#4DB5FF', '#1767EA'])
  const bubbles = $derived([
    { y: [25, 56], from: colors[0], to: colors[1], d: 'M 32.50 25.00 L 41.50 25.00 A 15.50 15.50 0 0 1 57.00 40.50 L 57.00 51.00 A 5.00 5.00 0 0 1 52.00 56.00 L 32.50 56.00 A 15.50 15.50 0 0 1 17.00 40.50 L 17.00 40.50 A 15.50 15.50 0 0 1 32.50 25.00 Z' },
    { y: [8, 39], from: colors[2], to: colors[3], d: 'M 22.50 8.00 L 31.50 8.00 A 15.50 15.50 0 0 1 47.00 23.50 L 47.00 23.50 A 15.50 15.50 0 0 1 31.50 39.00 L 12.00 39.00 A 5.00 5.00 0 0 1 7.00 34.00 L 7.00 23.50 A 15.50 15.50 0 0 1 22.50 8.00 Z' },
    { y: [25, 39], from: '#FFDD55', to: '#FFB91F', d: 'M 32.50 25.00 L 46.93 25.00 A 15.50 15.50 0 0 1 31.50 39.00 L 17.07 39.00 A 15.50 15.50 0 0 1 32.50 25.00 Z' },
  ])
</script>

<svg viewBox="7 8 50 48" aria-hidden="true">
  <defs>{#each bubbles as b, i (i)}<linearGradient id="{id}-{i}" x1="0" y1={b.y[0]} x2="0" y2={b.y[1]} gradientUnits="userSpaceOnUse"><stop stop-color={b.from} /><stop offset="1" stop-color={b.to} /></linearGradient>{/each}</defs>
  {#each bubbles as b, i (i)}<path d={b.d} fill="url(#{id}-{i})" />{/each}
</svg>
