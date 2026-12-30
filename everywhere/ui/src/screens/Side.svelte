<script lang="ts">
  import { untrack } from 'svelte'
  import { cubicOut } from 'svelte/easing'
  import { closes } from '../lib/back'
  import { info } from '../lib/info.svelte'
  import { slide } from '../lib/motion'
  import { phone } from '../lib/phone'
  import { dims, rises, sheet } from '../lib/sheet'
  import { shared } from '../lib/shared.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import GroupPage from './GroupPage.svelte'
  import Info from './Info.svelte'

  /** The panel beside a chat, or a sheet over it on a phone: Chat Info, or the page of its group. */
  let { chat, narrow, done }: { chat: Chat; narrow: boolean; done: () => void } = $props()
  let panel = $state<HTMLElement>()
  const group = $derived(info.showsGroup ? store.groupOf(chat) : undefined)
  $effect.pre(() => { void chat.id; untrack(() => (info.shared = undefined)) })
  $effect(() => { void shared.refresh(chat) })
  export const focus = () => panel?.focus({ preventScroll: true })
  // The keyboard comes in when it asked for this. Over the chat there is nowhere else for it to be.
  $effect(() => { if (info.asked || narrow) untrack(() => { info.asked = false; focus() }) })
  // Another page starts at its top and takes the keyboard, unless it is there because you went to another chat.
  let was = { chat: '', page: '' }
  $effect(() => {
    const now = { chat: chat.id, page: `${!!info.shared} ${info.showsGroup}` }
    if (was.chat === now.chat && was.page !== now.page) untrack(() => { panel!.scrollTop = 0; focus() })
    // The page of a group stays while you go between its chats. The chat with one person has only its own.
    else if (was.chat && was.chat !== now.chat && chat.direct && info.showsGroup) untrack(() => info.open())
    was = now
  })
  // Back goes from what is in it to where that was opened.
  $effect(() => { if (info.shared || info.inside) return closes(() => info.back()) })
  const slides = (el: Element) => { if (phone) return rises(el); const { duration } = slide(); return { duration: narrow ? 0 : duration, easing: cubicOut, css: (_: number, u: number) => `transform: translateX(${u * 100}%)` } }
  const leaves = (el: Element) => phone ? rises(el) : { duration: 0 }
</script>

{#if phone}<div class="veil" transition:dims|global onclick={done} role="presentation"></div>{/if}
<!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
<aside class={{ narrow }} aria-label={group ? 'Group Info' : 'Chat Info'} tabindex="-1" bind:this={panel} in:slides|global out:leaves|global {@attach sheet(done)} onkeydown={e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); if (!info.back()) done() } }}>
  {#if group}<GroupPage {chat} {group} {narrow} {done} {focus} />{:else}<Info {chat} {narrow} {done} {focus} />{/if}
</aside>

<style>
  aside { position: absolute; z-index: 6; inset: var(--header) 12px 12px auto; width: 288px; display: flex; flex-direction: column; overflow-y: auto; border-radius: var(--panel); background: var(--panel-color); outline: 0; --panel-color: var(--sidebar); }
  .narrow { inset: 0; width: auto; border-radius: 0; --panel-color: var(--page); }
  :global(.phone) aside { position: fixed; z-index: 21; min-height: min(70%, 560px); --panel-color: var(--page); }
  /* What both pages are made of. */
  aside :global {
    .tool { flex: none; width: 28px; height: 28px; display: grid; place-items: center; color: var(--secondary); border-radius: var(--item); } .tool:hover { background: var(--hover); }
    .head { font-size: var(--t-second); font-weight: 600; line-height: 1.35; color: var(--secondary); cursor: default; }
    .agents { position: relative; display: grid; gap: 6px; margin-top: 6px; padding-left: 32px; }
    .agents::before { content: ''; position: absolute; left: 17.25px; top: 3px; bottom: 3px; width: 1.5px; border-radius: 1px; background: var(--secondary); opacity: 0.24; }
    .open { display: flex; align-items: center; gap: 8px; } .open p { flex: 1; min-width: 0; display: grid; gap: 2px; overflow-wrap: anywhere; } .open b { font-weight: 500; } .open span { font-size: var(--t-second); color: var(--secondary); }
    .revoke { flex: none; min-height: 28px; padding: 0 8px; font-size: var(--t-second); font-weight: 500; color: var(--accent); } .revoke:hover { background: var(--hover); }
    .leave { display: flex; align-items: center; justify-content: center; gap: 8px; min-height: 36px; font-weight: 500; color: var(--alert); border-radius: var(--pill); background: var(--page); } .leave:hover { background: color-mix(in srgb, var(--page), var(--ink) 8%); }
    .problem { font-size: var(--t-second); color: var(--alert); overflow-wrap: anywhere; }
  }
  .narrow :global(.leave) { background: var(--control); }
  :global(.phone) aside :global {
    .tool { width: 48px; height: 48px; } .agents { gap: 2px; margin-top: 2px; padding-left: 36px; } .agents::before { left: 19px; }
    .revoke { min-height: 48px; padding: 0 12px; margin-right: -12px; } .leave { min-height: 48px; }
  }
</style>
