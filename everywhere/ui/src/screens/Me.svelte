<script lang="ts">
  import { onDestroy } from 'svelte'
  import { problemOf } from '../lib/hilltop'
  import { picture } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import IconPicker from './IconPicker.svelte'

  // Your icon and name, everywhere you are. Press either to change it.
  let choosing = $state(false), button = $state<HTMLElement>(), problem = $state('')
  /** Shown while it's being saved. */
  let chosen = $state('')
  const icon = $derived(chosen || store.usualIcon()), name = $derived(store.myName ?? store.profile.name)
  void store.refreshProfile()
  onDestroy(() => you.finishName())

  async function choose(one: string) {
    chosen = one; problem = ''
    try { await store.setIcon(one) } catch (e) { problem = problemOf(e).message }
    chosen = ''
  }
  async function use(path: string) {
    problem = ''
    try { await store.setPicture(path) } catch (e) { problem = problemOf(e).message }
  }
  // A name you were still typing when you quit is where you left it.
  const put = (el: HTMLElement) => { if (store.myName !== undefined) el.focus() }
  /** The keyboard goes back to Settings. */
  const rest = (el: HTMLElement) => el.closest<HTMLElement>('[role=dialog]')?.focus()
  async function key(e: KeyboardEvent & { currentTarget: HTMLElement }) {
    if (e.isComposing) return
    const el = e.currentTarget
    if (e.key === 'Enter') { e.preventDefault(); await you.useName(); if (!you.nameProblem) rest(el) }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); you.draftName(undefined); rest(el) }
  }
</script>

<div class="me">
  <button class="icon" bind:this={button} onclick={() => (choosing = true)} aria-label="Change Your Icon" title="Change Your Icon" aria-haspopup="dialog" aria-expanded={choosing}>
    <img src={picture(icon, 'person', chosen ? undefined : store.myPicture, store.dark)} alt="" /><span class={{ choosing }} aria-hidden="true">Edit</span>
  </button>
  <!-- The words set the size, and the field lies over them, so its outline stays close. -->
  <div class="name" title="Change Your Name">
    <span aria-hidden="true">{name.trim() ? name : 'Your Name'}</span>
    <textarea value={name} rows="1" maxlength="80" placeholder="Your Name" aria-label="Your Name" spellcheck="false" enterkeyhint="done" {@attach put} onkeydown={key} onblur={() => { if (!store.menu) you.finishName() }}
      oninput={e => { const typed = e.currentTarget.value.replaceAll(/\s*\n\s*/g, ' '); you.draftName(typed); if (e.currentTarget.value !== typed) e.currentTarget.value = typed }}></textarea>
  </div>
  {#if you.nameProblem || problem}<p class="wrong" role="alert">{you.nameProblem || problem}</p>{/if}
</div>
{#if choosing && button}<IconPicker anchor={button} current={store.myPicture ? '' : icon} choose={one => void choose(one)} {use} close={() => (choosing = false)} />{/if}

<style>
  .me { display: flex; flex-direction: column; align-items: center; gap: 8px; }
  .icon { position: relative; width: 96px; height: 96px; border-radius: 50%; overflow: hidden; } .icon:active { transform: scale(0.97); } img { width: 96px; height: 96px; }
  .icon span { position: absolute; inset: auto 0 0; height: 24px; line-height: 22px; text-align: center; font-size: var(--t-detail); font-weight: 500; color: #fff; background: rgb(0 0 0 / 0.6); opacity: 0; transition: opacity var(--quick); }
  .icon:hover span, .icon:focus-visible span, .choosing { opacity: 1 !important; }
  .name { position: relative; max-width: 100%; min-width: 0; border-radius: var(--row); font-size: var(--t-screen); font-weight: 600; line-height: 1.2; text-align: center; }
  .name:hover { background: color-mix(in srgb, var(--control), transparent 30%); } .name:focus-within { background: none; box-shadow: inset 0 0 0 2px var(--accent); }
  .name span { display: block; padding: 4px 16px; white-space: pre-wrap; overflow-wrap: anywhere; visibility: hidden; }
  textarea { position: absolute; inset: 0; width: 100%; height: 100%; padding: 4px 16px; resize: none; overflow: hidden; text-align: center; overflow-wrap: anywhere; line-height: inherit; user-select: text; -webkit-user-select: text; }
  .wrong { text-align: center; }
  /* Nothing hovers over a phone, so the word is always there. */
  :global(.phone) .icon span { opacity: 1; } :global(.phone) .name span, :global(.phone) textarea { padding: 8px 16px; }
</style>
