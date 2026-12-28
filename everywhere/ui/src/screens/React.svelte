<script lang="ts">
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
    <div class="row" role="toolbar" aria-label="Emoji" tabindex="-1" onkeydown={key}>
      {#each quick as e, i}<button data-first={i ? undefined : ''} title="React {e}" aria-label="React {e}" onclick={o => reactions.chose(e, o.currentTarget)}>{e}</button>{/each}
      <button class="more" title="More Emoji" aria-label="More Emoji" onclick={() => (reactions.asking = { ...asking, all: true })}><Glyph name="more" /></button>
    </div>
  {/if}
</Popover>

<style>
  .row { display: flex; justify-content: space-between; padding: 8px; }
  button { width: calc(32px * var(--chrome)); height: calc(32px * var(--chrome)); display: grid; place-items: center; font-size: calc(18px * var(--chrome)); line-height: 1; border-radius: var(--pill); }
  button:hover { background: var(--control); }
  button:active { transform: scale(0.97); }
  :global(.phone) .row { padding: 16px 12px 8px; } :global(.phone) button { width: 48px; height: 48px; font-size: 28px; }
  .more { color: var(--secondary); }
</style>
