<script lang="ts">
  import { groupLetters, tileColor } from '../lib/groups'

  /** A group: its first letters on a color of its own. */
  let { group, size = 30 }: { group: { id: string; title: string }; size?: number } = $props()
</script>

<span class="tile" style:--s="{size}px" style:background={tileColor(group.id)} aria-hidden="true">{groupLetters(group.title)}</span>

<style>
  .tile { width: var(--s); height: var(--s); flex: none; display: grid; place-items: center; border-radius: calc(var(--s) * 0.28 * var(--round)); font-size: calc(var(--s) * 0.4); line-height: 1; font-weight: 700; letter-spacing: -0.02em; color: #fff; }
</style>
