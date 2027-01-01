<script lang="ts">
  import { dayName } from '../lib/chats'
  import { isPicture, symbolOf, waitsToBeAsked } from '../lib/files'
  import { files } from '../lib/files.svelte'
  import { copy, openLink } from '../lib/hilltop'
  import { detailOf, nameOfKind, nameOfShared, type SharedItem, type SharedPage } from '../lib/shared'
  import { shared } from '../lib/shared.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import { watched } from './Picture.svelte'

  /** Everything shared in the chat, one kind at a time. Pressing something goes to its message. */
  let { chat, kind = $bindable() }: { chat: Chat; kind?: SharedPage } = $props()
  const kinds = $derived(shared.kinds(chat.id)), now = $derived(kind && kind !== 'decisions' && kinds.includes(kind) ? kind : kinds[0])
  const parts = $derived(shared.lists.get(chat.id)?.parts), items = $derived(now && parts ? parts[now].items : [])
  const decisions = $derived(parts?.decisions.items ?? [])
  // The next ones are there before you get to them.
  const near = (i: number) => watched(on => {
    const page = kind === 'decisions' ? kind : now
    if (on && page && i >= (parts?.[page].items.length ?? 0) - 12) void shared.older(page, chat)
  })
  const missing = (i: SharedItem) => !files.shown.has(i.file!.id) && (i.file!.gone || waitsToBeAsked(i.file!) || ['failed', 'gone'].includes(files.states.get(i.file!.id)?.kind ?? ''))

  const go = (i: SharedItem) => void store.go(i.message, nameOfShared(i))

  /** What can be done with it without going there. */
  function menu(e: MouseEvent, i: SharedItem) {
    e.preventDefault(); e.stopPropagation()
    const { link, file } = i
    const choices = link ? [{ name: 'Open Link', go: () => void openLink(link.address) }, { name: 'Copy Link', go: () => void copy(link.address) }] : files.choices(file!, i.message).slice(isPicture(file!) ? 1 : 0)
    if (choices.length) store.menu = { x: e.clientX, y: e.clientY, items: choices }
  }
  function turn(e: KeyboardEvent) {
    const by = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0, to = kinds[kinds.indexOf(now!) + by]
    if (!by || !to) return
    e.preventDefault(); e.stopPropagation(); kind = to
    ;(e.currentTarget as HTMLElement).querySelectorAll('button')[kinds.indexOf(to)]?.focus()
  }
</script>

<div class="shared">
  {#if kind === 'decisions'}
    <div class="list decisions">
      {#each decisions as d, i (d.id)}
        <button class="item" onclick={() => void store.go(d, d.title)} {@attach near(i)}>
          <span class="about"><b>{d.text}</b><small>{d.title} · {dayName(d.at, store.now)}</small></span>
        </button>
      {/each}
    </div>
  {:else}
    {#if kinds.length > 1}
      <!-- svelte-ignore a11y_interactive_supports_focus -->
      <div class="kinds" role="tablist" aria-label="Show" onkeydown={turn}>{#each kinds as k (k)}<button role="tab" aria-selected={k === now} tabindex={k === now ? 0 : -1} onclick={() => (kind = k)}>{nameOfKind(k)}</button>{/each}</div>
    {/if}
    {#key now}
      <div class={['list', now]}>
        {#each items as i, n (i.id)}
          {const about = $derived(`${nameOfShared(i)}, ${detailOf(i, store.now)}`)}
          {#if now === 'pictures'}
            {const src = $derived(files.shown.get(i.file!.id))}
            <button class="tile" title={about} aria-label={about} onclick={() => go(i)} oncontextmenu={e => menu(e, i)} {@attach near(n)} {@attach watched(on => on ? files.appear(i.file!, i.message) : files.leave(i.file!))}>
              {#if src}<img {src} alt="" decoding="async" draggable="false" />{:else if missing(i)}<Glyph name="photo" size={20} />{/if}
            </button>
          {:else}
            <button class="item" title={i.link?.address ?? i.file!.name} aria-label={about} onclick={() => go(i)} oncontextmenu={e => menu(e, i)} {@attach near(n)}>
              <span class="icon"><Glyph name={i.file ? symbolOf(i.file) : 'link'} /></span>
              <span class="about">{#if i.link}<b class="two">{i.link.words}</b>{:else}<b class="cut"><span class="line">{i.file!.name.slice(0, -8)}</span><span>{i.file!.name.slice(-8)}</span></b>{/if}<small class="two">{detailOf(i, store.now)}</small></span>
            </button>
          {/if}
        {/each}
      </div>
    {/key}
  {/if}
</div>

<style>
  .shared { flex: 1; display: flex; flex-direction: column; min-height: 0; }
  .kinds { flex: none; display: flex; margin: 0 20px 4px; padding: 2px; border-radius: var(--item); background: var(--control); }
  .kinds button { flex: 1; min-height: 24px; text-align: center; font-weight: 500; border-radius: calc(6px * var(--round)); } .kinds [aria-selected=true] { background: var(--page); box-shadow: 0 1px 2px rgb(0 0 0 / 0.14); }
  .list { flex: 1; min-height: 0; overflow-y: auto; padding: 16px 20px; mask-image: linear-gradient(transparent, #000 12px calc(100% - 12px), transparent); }
  .pictures { display: grid; grid-template-columns: repeat(auto-fill, minmax(80px, 1fr)); gap: 4px; align-content: start; }
  .tile { position: relative; aspect-ratio: 1; overflow: hidden; display: grid; place-items: center; border-radius: var(--item); background: var(--code); color: var(--secondary); }
  .tile::after { content: ''; position: absolute; inset: 0; border-radius: inherit; box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--ink), transparent 92%); }
  img { position: absolute; width: 100%; height: 100%; object-fit: cover; animation: come var(--quick) ease-out; } @keyframes come { from { opacity: 0; } }
  .item { width: calc(100% + 16px); margin: 0 -8px; min-height: 44px; display: flex; align-items: center; gap: 10px; padding: 6px 8px; } .item:hover { background: var(--page); }
  .icon { width: 22px; flex: none; display: grid; place-items: center; color: var(--accent); } .about { flex: 1; min-width: 0; display: grid; gap: 2px; }
  b { font-size: var(--t-control); font-weight: 500; } .cut { display: flex; min-width: 0; white-space: pre; } small { font-size: var(--t-second); color: var(--secondary); }
  .decisions { padding-top: 12px; } .decisions .about { gap: 4px; overflow-wrap: anywhere; } .decisions .item { padding-block: 8px; }
  .two { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; overflow-wrap: anywhere; }
  /* All of Chat Info scrolls as one page. */
  :global(.phone) .shared { flex: none; } :global(.phone) .list { overflow: visible; mask-image: none; padding: 12px var(--side); } :global(.phone) .pictures { grid-template-columns: repeat(auto-fill, minmax(100px, 1fr)); }
  :global(.phone) .kinds { margin: 8px var(--side) 0; padding: 3px; border-radius: var(--pill); } :global(.phone) .kinds button { min-height: 44px; border-radius: var(--pill); } :global(.phone) .item { min-height: 60px; gap: 14px; }
</style>
