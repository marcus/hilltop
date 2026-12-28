<script lang="ts">
  import type { Snippet } from 'svelte'
  import { picture } from '../lib/icons'
  import Glyph from './Glyph.svelte'
  import Valley from './Valley.svelte'

  /** The painting, a title and what there is to do under it. For starting, joining and signing in. */
  let { title, face, problem, close, back, children }: { title: string; face?: string; problem?: string; close?: () => void; back?: () => void; children: Snippet } = $props()
</script>

<main>
  <Valley />
  <div class="scroll">
    <div class="form">
      {#if face}<img src={picture(face, 'person')} alt="" />{/if}
      <h1>{title}</h1>
      <div class="content">{@render children()}</div>
      {#if problem}<p class="problem" role="alert">{problem}</p>{/if}
    </div>
  </div>
  {#if back}<button class="corner left" onclick={back} aria-label="Back" title="Back"><Glyph name="back" /></button>{/if}
  {#if close}<button class="corner" onclick={close} aria-label="Close" title="Close"><Glyph name="close" size={16} /></button>{/if}
</main>

<style>
  main { position: relative; flex: 1; min-width: 0; height: 100%; overflow: hidden; background: var(--page); container-type: size; }
  .scroll { position: relative; height: 100%; overflow-y: auto; }
  /* On a tall window the hills sit lower. The form stays in the open sky. */
  .form { min-height: max(58cqh, 100cqh - 35cqw); display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 20px; padding: 16px 36px; }
  img { width: 68px; height: 68px; }
  h1 { max-width: 100%; font-size: var(--t-screen); line-height: 1.2; font-weight: 600; text-align: center; text-wrap: balance; overflow-wrap: anywhere; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 3; line-clamp: 3; overflow: hidden; }
  .content { width: 100%; max-width: calc(288px * max(1, var(--chrome))); display: flex; flex-direction: column; align-items: center; gap: 12px; }
  .problem { max-width: 420px; color: var(--alert); text-align: center; text-wrap: balance; }
  .corner { position: absolute; z-index: 1; top: 14px; right: 14px; width: 32px; height: 32px; display: grid; place-items: center; color: var(--secondary); border-radius: var(--pill); }
  .corner:hover { background: color-mix(in srgb, transparent, var(--ink) 10%); } .left { left: 14px; }
  @container (max-height: 599px) { .form { min-height: max(62cqh, 100cqh - 35cqw); gap: 12px; } img { width: 52px; height: 52px; } }
  @container (max-width: 360px) { .form { padding-inline: 20px; } }
  :global(.phone) .corner { top: calc(var(--safe-top) + 4px); right: 4px; width: 48px; height: 48px; } :global(.phone) .left { left: 4px; right: auto; } :global(.phone) .form { padding: calc(var(--safe-top) + 52px) 28px calc(var(--foot) + 16px); } :global(.phone) .content { max-width: 360px; }
</style>
