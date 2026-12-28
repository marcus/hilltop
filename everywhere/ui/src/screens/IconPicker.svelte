<script lang="ts">
  import { birds, picture } from '../lib/icons'
  import Popover from './Popover.svelte'

  /** A person's icon, from the ones nobody else has. */
  let { anchor, current, taken = [], choose, close }: { anchor: HTMLElement; current: string; taken?: (string | undefined)[]; choose: (icon: string) => void; close: () => void } = $props()
  const free = $derived(birds.filter(i => !taken.includes(i.name)))
  let grid = $state<HTMLElement>()
  function key(e: KeyboardEvent) {
    const all = [...grid!.children] as HTMLElement[], at = all.indexOf(document.activeElement as HTMLElement), row = all.findIndex(b => b.offsetTop > all[0]!.offsetTop)
    const by = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -row, ArrowDown: row }[e.key], to = by && all[at + by]
    if (!by) return
    e.preventDefault()
    if (to) to.focus()
  }
</script>

<Popover {anchor} {close} label="Change Your Icon" width={344}>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class="grid" bind:this={grid} onkeydown={key}>
    {#each free as i (i.name)}<button class={{ current: i.name === current }} data-first={i.name === current ? '' : undefined} aria-label={i.says} aria-pressed={i.name === current} title={i.says} onclick={() => { close(); choose(i.name) }}><img src={picture(i.name, 'person')} alt="" decoding="async" /></button>{/each}
  </div>
</Popover>

<style>
  .grid { max-height: 300px; overflow-y: auto; display: grid; grid-template-columns: repeat(auto-fill, 44px); justify-content: center; gap: 8px; padding: 14px; }
  button { width: 44px; height: 44px; padding: 2px; border-radius: 50%; } button:hover { background: var(--hover); }
  img { width: 40px; height: 40px; }
  .current { box-shadow: inset 0 0 0 2.5px var(--accent); }
  :global(.phone) .grid { max-height: none; grid-template-columns: repeat(auto-fill, 56px); gap: 12px; padding: 8px var(--side) 16px; } :global(.phone) button { width: 56px; height: 56px; } :global(.phone) img { width: 52px; height: 52px; }
</style>
