<script lang="ts">
  import { tick } from 'svelte'
  import { store, type Menu } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'

  let { menu }: { menu: Menu } = $props()
  let choice = $state(-1), panel = $state<HTMLElement>()
  // Inside the window, whichever corner it was asked for in.
  let left = $state(0), top = $state(0)
  $effect(() => {
    const { width, height } = panel!.getBoundingClientRect()
    left = Math.max(8, Math.min(menu.x, innerWidth - width - 8)); top = Math.max(8, menu.y + height > innerHeight - 8 ? menu.y - height : menu.y)
    const before = document.activeElement as HTMLElement | null
    panel!.focus({ preventScroll: true })
    return () => before?.focus({ preventScroll: true })
  })
  function go(i: number) { const item = menu.items[i]; store.menu = undefined; void tick().then(() => item?.go()) }
  function key(e: KeyboardEvent) {
    const n = menu.items.length
    if (e.key === 'ArrowDown') choice = (choice + 1) % n
    else if (e.key === 'ArrowUp') choice = (choice + n - (choice < 0 ? 0 : 1)) % n
    else if (e.key === 'Enter' && choice >= 0) go(choice)
    else if (e.key === 'Escape') store.menu = undefined
    e.preventDefault(); e.stopPropagation()
  }
</script>

<svelte:window onblur={() => (store.menu = undefined)} onresize={() => (store.menu = undefined)} />
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="behind" onpointerdown={e => { if (e.target === e.currentTarget) store.menu = undefined }} oncontextmenu={e => e.preventDefault()}>
  <div class="floats" role="menu" tabindex="-1" bind:this={panel} style:left="{left}px" style:top="{top}px" onkeydown={key}>
    {#each menu.items as item, i}
      <button class={{ chosen: i === choice }} role={item.on === undefined ? 'menuitem' : 'menuitemradio'} aria-checked={item.on} tabindex="-1" onpointermove={() => (choice = i)} onpointerleave={() => (choice = -1)} onclick={() => go(i)}>{#if item.on !== undefined}<span>{#if item.on}<Glyph name="check" size={14} />{/if}</span>{/if}{item.name}</button>
    {/each}
  </div>
</div>

<style>
  .behind { position: fixed; z-index: 30; inset: 0; }
  .floats { position: absolute; min-width: 168px; padding: 4px; outline: 0; }
  span { width: 14px; }
  button { display: flex; align-items: center; gap: 8px; width: 100%; height: 30px; padding: 0 10px; border-radius: var(--item); white-space: nowrap; }
</style>
