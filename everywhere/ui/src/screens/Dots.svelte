<script lang="ts">
  /** A reply is on its way. As tall as a line of words, which come in its place. */
  let { moving = true }: { moving?: boolean } = $props()
</script>

<p class={{ moving }} aria-hidden="true"><i></i><i></i><i></i></p>

<style>
  p { height: 1.45em; display: flex; align-items: center; gap: 4px; }
  i { width: 5px; height: 5px; border-radius: 50%; background: var(--secondary); opacity: 0.6; }
  .moving i { animation: dots 1.2s infinite; } .moving i:nth-child(2) { animation-delay: 0.2s; } .moving i:nth-child(3) { animation-delay: 0.4s; }
  @keyframes dots { 0%, 60%, 100% { opacity: 0.35; } 30% { opacity: 1; } }
</style>
