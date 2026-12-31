<script lang="ts">
  import { about } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { phone } from '../lib/phone'
  import { store, type Item } from '../lib/store.svelte'
  import type { Chat, Member } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** Someone in a chat or a group, and what can be done about them. `icon` is there on your own row, to change yours. */
  let { room, member: m, nested = false, items = [], icon }: { room: Chat; member: Member; nested?: boolean; items?: Item[]; icon?: (from: HTMLElement) => void } = $props()
  const f = $derived(faceOf(room, m)), src = $derived(picture(f.icon, f.kind, f.photo, store.dark))
  let mine = $state<HTMLElement>()
  function options(e: MouseEvent) { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); store.menu = { x: r.right - 190, y: r.bottom + 4, name: m.name, items } }
</script>

<div class={['member', { nested }]}>
  {#if icon}<button class="mine" bind:this={mine} onclick={() => icon(mine!)} aria-haspopup="dialog" aria-label="Change Your Icon" title="Change Your Icon"><img {src} alt="" /></button>
  {/if}
  <button class="profile" aria-label="Show {m.name}’s Profile" onclick={() => (store.memberPage = { room: room.id, member: idOf(m) })}>
    {#if !icon}<img {src} alt="" />{/if}
    <span class="words"><b>{m.name}</b>{#if about(m, nested)}<span aria-hidden={nested}>{about(m, nested)}</span>{#if nested}<span class="unseen">{about(m)}</span>{/if}{/if}</span>
  </button>
  <!-- The icon beside your name says the same to a screen reader. -->
  {#if phone && icon}<button class="change" tabindex="-1" aria-hidden="true" onclick={() => icon(mine!)}>Change Icon</button>{/if}
  {#if items.length}<button class="tool" onclick={options} aria-haspopup="menu" aria-label="Options for {m.name}" title="Options for {m.name}"><Glyph name="more" size={16} /></button>{/if}
</div>

<style>
  .member { display: flex; align-items: center; gap: 11px; } img { width: 36px; height: 36px; flex: none; }
  .nested { gap: 10px; } .nested img { width: 28px; height: 28px; }
  .mine { flex: none; border-radius: 50%; } .mine:hover { box-shadow: 0 0 0 2px var(--panel-color), 0 0 0 4px var(--outline); }
  .profile { display: flex; align-items: center; gap: inherit; flex: 1; min-width: 0; text-align: left; align-self: stretch; }
  .words { flex: 1; min-width: 0; display: grid; gap: 2px; overflow-wrap: anywhere; } b { font-weight: 500; } .words span:not(.unseen) { font-size: var(--t-second); color: var(--secondary); }
  .change { flex: none; min-height: 48px; padding: 0 12px; margin-right: -12px; font-size: var(--t-second); font-weight: 500; color: var(--accent); }
  :global(.phone) { .member { min-height: 48px; } img { width: 40px; height: 40px; } .nested { min-height: 48px; } .nested img { width: 32px; height: 32px; } .tool { margin: -4px -8px -4px 0; } }
  :global(.phone.large) .change { display: none; }
</style>
