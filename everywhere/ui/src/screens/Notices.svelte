<script lang="ts">
  import { android } from '../lib/phone'
  import { notificationSettings, play } from '../lib/hilltop'
  import { store } from '../lib/store.svelte'
  import type { Sound } from '../lib/types'
  import Glyph from './Glyph.svelte'

  const names: Record<Sound, string> = { system: 'System Default', chirp: 'Chirp', marimba: 'Marimba', glass: 'Glass', pebble: 'Pebble', bell: 'Bell', none: 'None' }
  function choose(sound: Sound) { store.sound = sound; store.keep(); if (sound !== 'none') void play(sound) }
  function open(e: MouseEvent & { currentTarget: HTMLElement }) {
    const r = e.currentTarget.getBoundingClientRect()
    store.menu = { x: r.right - 168, y: r.bottom + 4, items: (Object.keys(names) as Sound[]).map(s => ({ name: names[s], on: s === store.sound, go: () => choose(s) })) }
  }
</script>

{#if android}<div class="row"><span>Notifications</span><button class="act" onclick={() => void notificationSettings()}>Android Settings</button></div>{/if}
<div class="row"><span>Sound</span>{#if store.sound !== 'none'}<button class="play" aria-label="Play {names[store.sound]}" title="Play {names[store.sound]}" onclick={() => void play(store.sound)}><Glyph name="play" size={20} /></button>{/if}<button class="act pop" aria-haspopup="menu" aria-label="Sound: {names[store.sound]}" onclick={open}>{names[store.sound]}<Glyph name="either" size={14} /></button></div>
<p class="small">Set notifications for each chat in Chat Info.</p>

<style>
  .play { width: 36px; height: 36px; flex: none; margin-right: -8px; display: grid; place-items: center; border-radius: var(--pill); color: var(--secondary); } .play:hover { color: var(--ink); }
  .pop { display: flex; align-items: center; gap: 8px; padding-right: 10px; } p { margin-top: 12px; }
  :global(.phone) .play { width: 48px; height: 48px; } :global(.phone) p { margin-top: 4px; }
</style>
