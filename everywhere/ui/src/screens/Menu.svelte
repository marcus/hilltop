<script lang="ts">
  import { tick } from 'svelte'
  import { store, type Item, type Menu } from '../lib/store.svelte'
  import Glyph from './Glyph.svelte'

  let { menu }: { menu: Menu } = $props()
  let choice = $state(-1), panel = $state<HTMLElement>(), second = $state<HTMLElement>()
  // Inside the window, whichever corner it was asked for in.
  let left = $state(0), top = $state(0)
  $effect(() => {
    const { width, height } = panel!.getBoundingClientRect()
    left = Math.max(8, Math.min(menu.x, innerWidth - width - 8)); top = Math.max(8, menu.y + height > innerHeight - 8 ? menu.y - height : menu.y)
    const before = document.activeElement as HTMLElement | null, at = getSelection(), { anchorNode: a, anchorOffset: from = 0, focusNode: b, focusOffset: to = 0 } = at ?? {}
    panel!.focus({ preventScroll: true })
    return () => {
      before?.focus({ preventScroll: true })
      // WebKit puts the insertion point at the start of what it goes back to.
      if (a && b && before?.isContentEditable && before.contains(a) && before.contains(b)) at!.setBaseAndExtent(a, from, b, to)
    }
  })
  // One item can hold a menu of its own, which opens beside it.
  let open = $state(-1), choice2 = $state(-1), left2 = $state(0), top2 = $state(0)
  const inner = $derived(menu.items[open]?.items)
  $effect(() => {
    if (!inner || !second) return
    const from = panel!.querySelectorAll('button')[open]!.getBoundingClientRect(), { width, height } = second.getBoundingClientRect()
    const right = from.right + 2 + width <= innerWidth - 8
    left2 = right ? from.right + 2 : Math.max(8, from.left - width - 2)
    top2 = Math.max(8, Math.min(from.top - 4, innerHeight - height - 8))
  })
  const check = $derived(menu.items.some(i => i.on !== undefined))
  function go(item?: Item) { if (!item || item.off || item.items) return; store.menu = undefined; void tick().then(() => item.go?.()) }
  function over(i: number) { choice = i; if (open !== i) { open = menu.items[i]?.items ? i : -1; choice2 = -1 } }
  /** The next one that can be chosen. What can't be undone comes last, and is only reached by going down to it, never by going up from the top. */
  function next(items: Item[], from: number, by: number) {
    const n = items.length
    for (let i = 1; i <= n; i++) { const at = (from < 0 && by < 0 ? n - i : from + by * i + n * n) % n; if (!items[at]!.off && !(items[at]!.alert && by < 0 && (from < 0 || at > from))) return at }
    return from
  }
  function key(e: KeyboardEvent) {
    const by = e.key === 'ArrowDown' ? 1 : e.key === 'ArrowUp' ? -1 : 0
    if (by && inner && choice2 >= 0) choice2 = next(inner, choice2, by)
    else if (by) { choice = next(menu.items, choice, by); open = -1 }
    else if (choice2 >= 0 && (e.key === 'ArrowLeft' || e.key === 'Escape')) { open = -1; choice2 = -1 }
    else if (menu.items[choice]?.items && choice2 < 0 && ['Enter', 'ArrowRight', ' '].includes(e.key)) { open = choice; choice2 = next(menu.items[choice]!.items!, -1, 1) }
    else if (e.key === 'Enter' || e.key === ' ') go(inner && choice2 >= 0 ? inner[choice2] : menu.items[choice])
    else if (e.key === 'Escape') store.menu = undefined
    e.preventDefault(); e.stopPropagation()
  }
</script>

{#snippet row(item: Item, chosen: boolean, checks: boolean, over: () => void, out: () => void)}
  {#if item.line}<hr />{/if}
  <button class={{ chosen, alert: item.alert }} role={item.on === undefined ? 'menuitem' : 'menuitemcheckbox'} aria-checked={item.on} aria-haspopup={item.items ? 'menu' : undefined} disabled={item.off} tabindex="-1" onpointermove={over} onpointerleave={out} onclick={() => go(item)}>
    {#if checks}<i>{#if item.on}<Glyph name="check" size={14} />{/if}</i>{/if}<span class="says line">{item.name}{#if item.about}<small class="line">{item.about}</small>{/if}</span>{#if item.key}<kbd>{item.key}</kbd>{/if}{#if item.items}<kbd class="more"><Glyph name="back" size={12} /></kbd>{/if}
  </button>
{/snippet}

<svelte:window onblur={() => (store.menu = undefined)} onresize={() => (store.menu = undefined)} />
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="behind" onmousedown={e => { if (e.target === e.currentTarget) { e.preventDefault(); store.menu = undefined } }} oncontextmenu={e => e.preventDefault()}>
  <div class="floats outer" role="menu" tabindex="-1" bind:this={panel} style:left="{left}px" style:top="{top}px" onkeydown={key}>
    {#each menu.items as item, i}{@render row(item, i === choice || i === open, check, () => over(i), () => { if (open !== i) choice = -1 })}{/each}
  </div>
  {#if inner}
    <div class="floats" role="menu" bind:this={second} style:left="{left2}px" style:top="{top2}px">
      {#each inner as item, i}{@render row(item, i === choice2, inner.some(o => o.on !== undefined), () => (choice2 = i), () => (choice2 = -1))}{/each}
    </div>
  {/if}
</div>

<style>
  .behind { position: fixed; z-index: 30; inset: 0; }
  .floats { position: absolute; min-width: 168px; max-height: calc(100% - 16px); overflow-y: auto; padding: 4px; outline: 0; }
  button { display: flex; align-items: center; gap: 8px; width: 100%; min-height: 30px; padding: 0 10px; border-radius: var(--item); white-space: nowrap; }
  .outer { max-width: min(340px, 100% - 16px); } .says { min-width: 0; } small { display: block; font-size: var(--t-second); color: var(--secondary); } .chosen small { color: inherit; } button:has(small) { min-height: 46px; }
  button:disabled { color: var(--secondary); } .alert { color: var(--alert); } .alert.chosen { color: var(--selection-ink); }
  i { width: 14px; } kbd { margin-left: auto; padding-left: 20px; } .more { transform: scaleX(-1); padding: 0 20px 0 0; }
  hr { height: 1px; margin: 4px 10px; border: 0; background: var(--divider); }
</style>
