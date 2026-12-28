<script lang="ts">
  import { picture } from '../lib/icons'
  import { colorsOf, cssOf } from '../lib/look'
  import { store } from '../lib/store.svelte'
  import type { Appearance } from '../lib/types'

  // Hilltop's own window, very small, in each of its looks. Auto is the system's theme, or half of each where there is none.
  const all: [Appearance, string][] = [['auto', 'Auto'], ['light', 'Light'], ['dark', 'Dark']]
  const css = (look: Appearance) => cssOf(look === 'auto' ? colorsOf(store.system, false) : colorsOf({ theme: '', dark: false, round: 1 }, look === 'dark')).map(pair => pair.join(':')).join(';')
  const windows = (look: Appearance): Appearance[] => look === 'auto' && !store.system.colors ? ['light', 'dark'] : [look]
  function choose(look: Appearance) { store.appearance = look; store.keep() }
  function key(e: KeyboardEvent & { currentTarget: HTMLElement }) {
    const by = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0, to = all.findIndex(([l]) => l === store.appearance) + by
    if (!by || !all[to]) return
    e.preventDefault(); choose(all[to][0]);
    (e.currentTarget.children[to] as HTMLElement).focus()
  }
</script>

<div class="all" role="radiogroup" tabindex="-1" aria-label="Appearance" onkeydown={key}>
  {#each all as [look, name]}
    {const chosen = $derived(look === store.appearance)}
    <button role="radio" aria-checked={chosen} tabindex={chosen ? 0 : -1} class={{ on: chosen }} onclick={() => choose(look)}>
      <span class="picture" aria-hidden="true">
        {#each windows(look) as one, i}
          <span class={['window', { half: i }]} style={css(one)}>
            <span class="list">{#each [14, 11, 13] as w, n}<span class={{ first: !n }}><i style:width="{w}px"></i></span>{/each}</span>
            <span class="chat">
              {#each [['bird-1', 'person', 30, 22], ['sky-5', 'agent', 26, 33]] as const as [icon, kind, a, b]}<span class="said"><img src={picture(icon, kind)} alt="" /><span><i style:width="{a}px"></i><i style:width="{b}px"></i></span></span>{/each}
              <span class="box"></span>
            </span>
          </span>
        {/each}
      </span>
      <span class="name">{name}</span>
    </button>
  {/each}
</div>

<style>
  .all { display: flex; flex-wrap: wrap; justify-content: center; gap: 16px; margin-top: 28px; }
  button { display: flex; flex-direction: column; align-items: center; gap: 8px; } button:focus-visible { outline: 0; }
  .picture { position: relative; width: 88px; height: 60px; border-radius: calc(8px * var(--round)); box-shadow: 0 0 0 0.5px var(--outline); }
  .on .picture::after { content: ''; position: absolute; inset: -4px; border: 2px solid var(--accent); border-radius: calc(11px * var(--round)); }
  .name { padding: 2px 8px; font-size: var(--t-second); color: var(--secondary); border-radius: var(--pill); } .on .name { font-weight: 600; color: var(--ink); }
  button:focus-visible .name { background: var(--button); color: var(--on-button); }
  .window { position: absolute; inset: 0; display: flex; border-radius: inherit; overflow: hidden; background: var(--page); } .half { clip-path: inset(0 0 0 50%); }
  .list { width: 30px; padding: 13px 4px 4px; display: flex; flex-direction: column; gap: 3px; background: var(--sidebar); --line: var(--secondary); }
  .list > span { width: 22px; padding: 3px; border-radius: calc(3px * var(--round)); } .first { background: var(--selection); --line: var(--selection-ink); }
  i { display: block; height: 2px; border-radius: 1px; background: var(--line); opacity: 0.7; }
  .chat { flex: 1; padding: 6px; display: flex; flex-direction: column; gap: 5px; --line: var(--ink); }
  .said { display: flex; gap: 3px; } .said img { width: 10px; height: 10px; } .said span { padding-top: 2px; display: flex; flex-direction: column; gap: 3px; }
  .box { height: 7px; margin-top: auto; border-radius: calc(4px * var(--round)); box-shadow: inset 0 0 0 0.5px var(--outline); }
  @media (max-width: 420px) { .all { gap: 8px; } }
  :global(.phone) .all { gap: 12px; justify-content: space-around; } :global(.phone) button { min-width: 96px; padding-top: 4px; } :global(.phone) .name { padding: 6px 10px; }
</style>
