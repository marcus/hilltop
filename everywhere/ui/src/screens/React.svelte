<script lang="ts">
  import { photoAt } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import { quick } from '../lib/emoji'
  import { reactions, type Asking } from '../lib/reactions.svelte'
  import EmojiPicker from './EmojiPicker.svelte'
  import Glyph from './Glyph.svelte'
  import Popover from './Popover.svelte'

  /** The few that people use most, in a row, then all of them. */
  let { asking, anchor }: { asking: Asking; anchor?: HTMLElement } = $props()
  function key(e: KeyboardEvent) {
    const by = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0
    if (!by) return
    const all = [...(e.currentTarget as HTMLElement).children] as HTMLElement[]
    e.preventDefault(); all[(all.indexOf(document.activeElement as HTMLElement) + by + all.length) % all.length]!.focus()
  }
</script>

<Popover {anchor} label="React" bare width={asking.all ? 320 : 228} close={() => reactions.close()}>
  {#if asking.all}<EmojiPicker />
  {:else}
    {#if store.selected?.art?.length}
      <h3>Group Reactions</h3>
      <div class="art" role="toolbar" aria-label="Group Reactions" tabindex="-1" onkeydown={key}>
        {#each store.selected.art as item}
          <button title={item.name} aria-label="React {item.name}" onclick={e => reactions.chose(':' + item.id, e.currentTarget)}><img src={photoAt(item.picture)} alt={item.name} /></button>
        {/each}
      </div>
    {/if}
    <div class="row" role="toolbar" aria-label="Emoji" tabindex="-1" onkeydown={key}>
      {#each quick as e, i}<button data-first={i ? undefined : ''} title="React {e}" aria-label="React {e}" onclick={o => reactions.chose(e, o.currentTarget)}>{e}</button>{/each}
      <button class="more" title="More Emoji" aria-label="More Emoji" onclick={() => (reactions.asking = { ...asking, all: true })}><Glyph name="more" /></button>
    </div>
  {/if}
</Popover>

<style>
  h3 { padding: 12px 12px 4px; font-size: var(--t-second); color: var(--secondary); }
  .art { display: flex; flex-wrap: wrap; gap: 4px; max-height: 32vh; overflow-y: auto; padding: 0 8px; }
  img { width: 88%; border-radius: calc(28% * var(--round)); }
  .row { display: flex; justify-content: space-between; padding: 8px; }
  button { width: calc(32px * var(--chrome)); height: calc(32px * var(--chrome)); display: grid; place-items: center; font-size: calc(18px * var(--chrome)); line-height: 1; border-radius: var(--pill); }
  button:hover { background: var(--control); }
  button:active { transform: scale(0.97); }
  :global(.phone) .row { padding: 16px 12px 8px; } :global(.phone) button { width: 48px; height: 48px; font-size: 28px; }
  .more { color: var(--secondary); }
</style>
