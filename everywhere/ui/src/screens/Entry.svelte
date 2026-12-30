<script lang="ts">
  import type { Snippet } from 'svelte'
  import type { HTMLInputAttributes } from 'svelte/elements'
  import { picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'

  /** A field on a full screen. Its label is inside it, an icon before it, and whatever is given after it. */
  let { label, value = $bindable(), icon, photo, first = false, children, ...more }: { label: string; value: string; icon?: string; photo?: string; first?: boolean; children?: Snippet } & Omit<HTMLInputAttributes, 'value'> = $props()
  const put = (el: HTMLElement) => { if (first) el.focus() }
</script>

<label class={{ plain: icon === undefined }}>
  {#if icon !== undefined}<img src={picture(icon, 'person', photo, store.dark)} alt="" />{/if}
  <input bind:value {@attach put} placeholder={label} aria-label={label} spellcheck="false" autocomplete="off" {...more} />
  {@render children?.()}
</label>

<style>
  label { width: 100%; min-height: 44px; display: flex; align-items: center; gap: 10px; padding: 0 16px 0 6px; border-radius: var(--pill); background: var(--field); box-shadow: inset 0 0 0 1px var(--outline); font-size: var(--t-large); cursor: text; }
  label:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  .plain { padding-left: 18px; }
  img { width: 32px; height: 32px; flex: none; }
  input { flex: 1; min-width: 0; height: 44px; text-overflow: ellipsis; user-select: text; -webkit-user-select: text; }
  :global(.phone) label { min-height: 52px; } :global(.phone) input { height: 52px; } :global(.phone) img { width: 40px; height: 40px; }
</style>
