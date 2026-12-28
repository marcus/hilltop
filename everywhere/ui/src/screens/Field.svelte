<script lang="ts">
  import { untrack } from 'svelte'
  import type { HTMLInputAttributes } from 'svelte/elements'
  import { strongPassword } from '../lib/devices'
  import Glyph from './Glyph.svelte'

  // One line to type in, with a name above it. A password can be shown, and a new one can be made. Its kind is said the way password managers know it.
  let { value = $bindable(), name, label, above, large = false, first = false, make = false, autocomplete, inputmode, changed }:
    { value: string; name: string; /** What an empty one says. */ label: string; above?: string; large?: boolean; /** Takes the keyboard when it appears. */ first?: boolean; make?: boolean; autocomplete?: HTMLInputAttributes['autocomplete']; inputmode?: 'numeric' | 'email' | 'url'; changed?: () => void } = $props()
  const secret = $derived(!!autocomplete && String(autocomplete).endsWith('password'))
  let shown = $state(false), input = $state<HTMLInputElement>()
  const put = (el: HTMLElement) => { if (untrack(() => first)) el.focus({ preventScroll: true }) }
</script>

<div class={['whole', { large }]}>
  {#if above}<label for={name}>{above}</label>{/if}
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class="field" onpointerdown={e => { if (e.target === e.currentTarget) { e.preventDefault(); input?.focus() } }}>
    <input id={name} {name} bind:this={input} bind:value type={secret && !shown ? 'password' : 'text'} placeholder={label} aria-label={above ?? label} {autocomplete} {inputmode} spellcheck="false" autocapitalize="off" {@attach put} oninput={changed} />
    {#if secret}<button type="button" onclick={() => (shown = !shown)} aria-label={shown ? 'Hide Password' : 'Show Password'} title={shown ? 'Hide Password' : 'Show Password'}><Glyph name={shown ? 'hidden' : 'eye'} size={16} /></button>{/if}
  </div>
  {#if make}<button type="button" class="make link" onclick={() => { value = strongPassword(); shown = true; changed?.() }}>Make a Strong Password</button>{/if}
</div>

<style>
  .whole { width: 100%; display: flex; flex-direction: column; gap: 8px; }
  label { font-size: var(--t-second); font-weight: 500; color: var(--secondary); }
  .field { min-height: 36px; display: flex; align-items: center; gap: 8px; padding: 0 12px; border-radius: var(--pill); background: var(--field); box-shadow: inset 0 0 0 1px var(--outline); cursor: text; }
  .field:focus-within { box-shadow: inset 0 0 0 2px var(--accent); }
  .large .field { min-height: 44px; padding: 0 12px 0 18px; font-size: var(--t-large); }
  input { flex: 1; min-width: 0; height: 32px; user-select: text; -webkit-user-select: text; }
  .field button { width: 24px; height: 24px; flex: none; display: grid; place-items: center; color: var(--secondary); } .field button:hover { color: var(--ink); }
  .make { align-self: flex-start; font-size: var(--t-second); } .large .make { align-self: center; }
  :global(.phone) :is(.field, .large .field) { min-height: 48px; padding: 0 4px 0 18px; } :global(.phone) input { height: 48px; } :global(.phone) .field button { width: 48px; height: 48px; }
</style>
