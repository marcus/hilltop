<script lang="ts">
  import { phone } from '../lib/phone'
  import { sharePlace as place } from '../lib/chats'
  import { markup } from '../lib/markup.svelte'
  import { sharing } from '../lib/share.svelte'
  import { store } from '../lib/store.svelte'
  import Faces from './Faces.svelte'
  import Glyph from './Glyph.svelte'
  import Panel from './Panel.svelte'
  import Tray from './Tray.svelte'

  // Pick a chat, add a few words if you like, Send. The same as ShareView.swift.
  let list = $state<HTMLElement>(), words = $state<HTMLTextAreaElement>(), ok = $state<HTMLElement>()
  const nowhere = $derived(!sharing.chats.length)
  // The keyboard starts among the chats, and is there again after Mark Up.
  $effect(() => { const to = nowhere ? ok : list; if (!markup.open && !phone) requestAnimationFrame(() => { const on = document.activeElement; if (!on || on === document.body || on.getAttribute('role') === 'dialog') to?.focus() }) })
  $effect(() => { const id = sharing.chat; if (id) list?.querySelector('#to-' + id)?.scrollIntoView({ block: 'nearest' }) })

  function arrows(e: KeyboardEvent) {
    if (e.isComposing || e.ctrlKey || e.altKey || e.metaKey) return
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') sharing.move(e.key === 'ArrowDown' ? 1 : -1)
    else if (e.key === 'Enter') { if (!e.repeat) void sharing.send() }
    else return
    e.preventDefault()
  }
  function inList(e: KeyboardEvent) {
    // As on the Mac, Tab goes on to the words. The buttons are the other way around.
    if (e.key === 'Tab' && !e.shiftKey && !e.ctrlKey) { e.preventDefault(); e.stopPropagation(); words?.focus() } else arrows(e)
  }
  function inWords(e: KeyboardEvent) { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing && e.keyCode !== 229) { e.preventDefault(); if (!e.repeat) void sharing.send() } }
</script>

<Panel title="Share" onclose={() => sharing.cancel()}>
  <div class="share">
    <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
    <div class="box" onclick={e => { if (e.target === e.currentTarget) words?.focus() }}>
      <Tray {place} focus={() => (nowhere ? ok : words)?.focus()} />
      {#if !nowhere}<textarea bind:this={words} bind:value={sharing.words} rows="1" placeholder="Message" aria-label="Message" spellcheck="false" onkeydown={inWords}></textarea>{/if}
    </div>
    {#if sharing.problem}<p class="wrong" role="alert">{sharing.problem}</p>{/if}
    {#if nowhere}<p class="plain">Start or join a chat first. What you shared waits until then.</p>
    {:else}
      {#if sharing.hasMany}<label class="find"><Glyph name="search" size={15} /><input tabindex="0" bind:value={sharing.search} placeholder="Search" aria-label="Search" role="searchbox" spellcheck="false" autocomplete="off" onkeydown={arrows} /></label>{/if}
      <div class="list" role="listbox" aria-label="Chats" tabindex="0" aria-activedescendant={sharing.chat ? 'to-' + sharing.chat : undefined} bind:this={list} onkeydown={inList}>
        {#each sharing.shown as c (c.id)}
          {const chosen = $derived(c.id === sharing.chat)}
          {const group = $derived(c.group_title ?? store.groupOf(c)?.title)}
          <!-- svelte-ignore a11y_click_events_have_key_events -->
          <div class={['to', { chosen }]} id="to-{c.id}" role="option" tabindex="-1" aria-selected={chosen} onclick={() => sharing.pick(c.id)}><Faces chat={c} size={32} /><span class="label"><b>{c.title}</b>{#if group}<small>{group}</small>{/if}</span>{#if chosen}<Glyph name="check" size={16} />{/if}</div>
        {/each}
      </div>
    {/if}
    <div class="ends">
      <button class="act" onclick={() => sharing.cancel()}>Cancel</button>
      {#if nowhere}<button class="act first" bind:this={ok} onclick={() => sharing.stepAside()}>OK</button>{:else}<button class="act first" disabled={!sharing.canSend} onclick={() => void sharing.send()}>Send</button>{/if}
    </div>
  </div>
</Panel>

<style>
  .share { min-height: 0; display: flex; flex-direction: column; gap: 12px; }
  .share > :not(.list) { flex: none; }
  .box { border-radius: calc(24px * var(--round)); box-shadow: inset 0 0 0 1px var(--outline); cursor: text; } .box:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  textarea { display: block; width: 100%; field-sizing: content; max-height: calc(5lh + 24px); padding: 12px 16px; resize: none; overflow-y: auto; font-size: var(--t-message); line-height: 1.45; overflow-wrap: anywhere; user-select: text; -webkit-user-select: text; }
  .find { min-height: 32px; display: flex; align-items: center; gap: 8px; padding: 0 12px; border-radius: var(--pill); background: var(--field); color: var(--secondary); } .find:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  input { flex: 1; min-width: 0; height: 32px; color: var(--ink); user-select: text; -webkit-user-select: text; }
  .list { flex: 0 1 auto; min-height: 96px; max-height: 320px; margin: 0 -8px; padding: 2px 0; overflow-y: auto; border-radius: var(--row); } .list:focus { outline: 0; } .list:focus-visible:not(:has(.chosen)), .list:focus-visible .chosen { outline: 2px solid var(--accent); outline-offset: -2px; }
  .to { min-height: 44px; display: flex; align-items: center; gap: 12px; padding: 6px 12px 6px 8px; margin-bottom: 2px; border-radius: var(--row); cursor: default; } .to:not(.chosen):hover { background: var(--hover); } .chosen { background: var(--selection); }
  .to .label { flex: 1; min-width: 0; display: flex; align-items: baseline; gap: 6px; }
  .to b { flex: 0 1 auto; min-width: 0; font-weight: 500; overflow-wrap: anywhere; }
  .to small { flex: 0 1 auto; min-width: 0; font-size: var(--t-second); color: var(--secondary); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .ends { display: flex; justify-content: flex-end; gap: 8px; margin-top: 4px; }
  :global(.phone) .find { min-height: 48px; padding: 0 16px; background: var(--control); } :global(.phone) input { height: 48px; } :global(.phone) .to { min-height: 56px; gap: 14px; } :global(.phone) .list { max-height: 45vh; } :global(.phone) .ends { justify-content: space-between; }
</style>
