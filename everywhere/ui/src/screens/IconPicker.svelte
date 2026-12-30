<script lang="ts">
  import { birds, picture } from '../lib/icons'
  import { tileColor, tileColors } from '../lib/groups'
  import { choosePicture } from '../lib/hilltop'
  import { phone } from '../lib/phone'
  import Crop from './Crop.svelte'
  import Popover from './Popover.svelte'
  import Tile from './Tile.svelte'
  import type { ChatGroup } from '../lib/types'

  /** A person's icon, from the ones nobody else has, or a picture of their own. `current` is empty while they have one. For a `group`, its letters on each color. */
  let { anchor, current = '', taken = [], group, choose, use, close }: { anchor: HTMLElement; current?: string; taken?: (string | undefined)[]; group?: ChatGroup; choose: (icon: string) => void; use: (path: string) => Promise<unknown>; close: () => void } = $props()
  const all = $derived(group ? tileColors.map(c => ({ name: c.name, says: c.name[0]!.toUpperCase() + c.name.slice(1) })) : birds.filter(i => !taken.includes(i.name)))
  const now = $derived(!group ? current : group.icon?.picture === undefined ? tileColor(group).name : '')
  let grid = $state<HTMLElement>(), chosen = $state('')
  async function ask(camera: boolean) {
    const path = await choosePicture(camera)
    if (!path) return
    // The keyboard goes back there afterwards.
    anchor.focus({ preventScroll: true }); chosen = path
  }
  function key(e: KeyboardEvent) {
    const all = [...grid!.children] as HTMLElement[], at = all.indexOf(document.activeElement as HTMLElement), row = all.findIndex(b => b.offsetTop > all[0]!.offsetTop)
    const by = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -row, ArrowDown: row }[e.key], to = by && all[at + by]
    if (!by) return
    e.preventDefault()
    if (to) to.focus()
  }
</script>

{#if chosen}<Crop path={chosen} square={!!group} {use} {close} />
{:else}
<Popover {anchor} {close} label={group ? 'Change Group Icon' : 'Change Your Icon'} width={group ? 260 : 344}>
  <div class="own">
    <button class="act" onclick={() => void ask(false)}>Choose Picture{phone ? '' : '…'}</button>
    {#if phone}<button class="act" onclick={() => void ask(true)}>Take Photo</button>{/if}
  </div>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class={['grid', { tiles: group }]} bind:this={grid} onkeydown={key}>
    {#each all as i (i.name)}<button class={{ current: i.name === now }} data-first={i.name === now ? '' : undefined} aria-label={i.says} aria-pressed={i.name === now} title={i.says} onclick={() => { close(); choose(i.name) }}>{#if group}<Tile group={{ ...group, icon: { color: i.name } }} size={phone ? 64 : 48} />{:else}<img src={picture(i.name, 'person')} alt="" decoding="async" />{/if}</button>{/each}
  </div>
</Popover>
{/if}

<style>
  .grid { max-height: 300px; overflow-y: auto; display: grid; grid-template-columns: repeat(auto-fill, 44px); justify-content: center; gap: 8px; padding: 14px; }
  .own { display: flex; flex-wrap: wrap; gap: 8px; padding: 14px 14px 0; } .act { flex: 1; }
  .grid button { width: 44px; height: 44px; padding: 2px; border-radius: 50%; } .grid button:hover { background: var(--hover); }
  img { width: 40px; height: 40px; }
  .current { box-shadow: inset 0 0 0 2.5px var(--accent); }
  .tiles { grid-template-columns: repeat(4, 54px); gap: 4px; } .tiles button { width: 54px; height: 54px; padding: 3px; border-radius: calc(54px * 0.28 * var(--round)); }
  :global(.phone) .grid { max-height: none; grid-template-columns: repeat(auto-fill, 56px); gap: 12px; padding: 8px var(--side) 16px; } :global(.phone) .own { padding: 8px var(--side) 4px; } :global(.phone) .grid button { width: 56px; height: 56px; } :global(.phone) img { width: 52px; height: 52px; }
  :global(.phone) .tiles { grid-template-columns: repeat(4, 72px); gap: 8px; } :global(.phone) .tiles button { width: 72px; height: 72px; padding: 4px; border-radius: calc(72px * 0.28 * var(--round)); }
</style>
