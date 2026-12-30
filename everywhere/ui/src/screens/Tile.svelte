<script lang="ts">
  import { groupLetters, tileColor } from '../lib/groups'
  import { photoHere } from '../lib/icons'
  import type { GroupIcon } from '../lib/types'

  /** A group: its picture, or its first letters on a color of its own. */
  let { group, size = 30 }: { group: { id: string; title: string; icon?: GroupIcon }; size?: number } = $props()
  const photo = $derived(photoHere(group.icon?.picture))
</script>

<span class={['tile', { photo }]} style:--s="{size}px" style:background={photo ? `center / cover url("${photo}")` : tileColor(group).color} aria-hidden="true">{photo ? '' : groupLetters(group.title)}</span>

<style>
  .tile { width: var(--s); height: var(--s); flex: none; display: grid; place-items: center; border-radius: calc(var(--s) * 0.28 * var(--round)); font-size: calc(var(--s) * 0.4); line-height: 1; font-weight: 700; letter-spacing: -0.02em; color: #fff; }
  /* The same thin edge as on your own picture. */
  .photo { box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--ink), transparent 78%); }
</style>
