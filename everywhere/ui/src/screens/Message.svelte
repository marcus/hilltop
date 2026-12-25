<script lang="ts">
  import { clock, isActive, isMe, list, ownership, threadOf } from '../lib/chats'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { copy } from '../lib/hilltop'
  import { blocks, mostCells, mostPieces } from '../lib/markdown'
  import { files } from '../lib/files.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat, Message } from '../lib/types'
  import Code from './Code.svelte'
  import Files from './Files.svelte'
  import Glyph from './Glyph.svelte'
  import Summary from './Summary.svelte'
  import Words from './Words.svelte'

  let { chat, message, thread, continues, arrives, opening }: { chat: Chat; message: Message; thread?: string; continues: boolean; arrives: boolean; opening: () => void } = $props()

  // Nobody reads a hundred pages in a chat. The start is there, and the rest when it's asked for.
  const long = $derived(message.text.length > 20_000 && !store.opened.has(message.id))
  const text = $derived(long ? message.text.slice(0, 4000) : message.text)
  const parts = $derived(blocks(text))
  const huge = $derived(parts.reduce((n, b) => n + (b.kind === 'list' ? b.items.length : b.kind === 'table' ? Math.min(b.header.length * (b.rows.length + 1), mostCells) : 1), 0) > mostPieces)
  const names = $derived([...new Set([...(message.mentions ?? []), ...chat.members].map(m => m.name))])
  const face = $derived(message.from ? faceOf(chat, message.from) : { icon: '', kind: 'person' as const, name: '' })
  const mine = $derived(!!message.from && isMe(message.from))
  const whose = $derived.by(() => {
    const m = message.from && chat.members.find(m => idOf(m) === idOf(message.from!))
    return m ? ownership(m) : message.from?.agent ? 'agent' : ''
  })
  const quoted = $derived.by(() => {
    const r = message.reply_to
    if (!r) return
    const m = r.seat ? chat.members.find(m => idOf(m) === r.seat + '/' + (r.agent ?? '')) : chat.members.find(m => m.label === r.from)
    return m ? isMe(m) ? 'You' : m.name : r.from
  })
  // What the server doesn't have yet can't be answered.
  const answer = $derived(!thread && isActive(chat) && message.pos !== undefined ? () => store.openThread(threadOf(message)) : undefined)
  let over = $state(false)

  /** Right-clicking gives what can be copied here. In the message box the system's own menu stays. */
  function menu(e: MouseEvent) {
    e.preventDefault()
    const picked = getSelection()?.toString(), on = e.target as HTMLElement
    const link = on.closest<HTMLAnchorElement>('a[href]')?.getAttribute('href'), code = on.closest('.block')?.querySelector<HTMLElement>('.copy')
    const file = message.files?.find(f => f.id === on.closest<HTMLElement>('[data-file]')?.dataset.file)
    const items = [
      ...(file ? files.choices(file, message, on.closest<HTMLElement>('[data-opens]') ? () => on.closest<HTMLElement>('[data-opens]')!.click() : undefined) : []),
      ...(answer ? [{ name: 'Reply in Thread', go: answer }] : []),
      ...(picked ? [{ name: 'Copy', go: () => void copy(picked) }] : []),
      ...(link ? [{ name: 'Copy Link', go: () => void copy(link) }] : []),
      ...(code ? [{ name: 'Copy Code', go: () => code.click() }] : []),
      ...(message.text ? [{ name: 'Copy Message', go: () => void copy(message.text) }] : []),
    ]
    if (items.length) store.menu = { x: e.clientX, y: e.clientY, items }
  }

  // Waiting is only worth a word when it takes a moment.
  let slow = $state(false)
  $effect(() => {
    if (!message.pending || message.failed) { slow = false; return }
    // A file takes a moment, and shows how far it is. This is for when nothing is moving, as when it waits for one you sent before it.
    const sent = !!message.files && files.areSent(message)
    if (!sent && message.files?.some(f => files.sending.has(f.id))) { slow = false; return }
    const t = setTimeout(() => (slow = true), sent ? 3000 : Math.max(0, message.at + (message.files ? 3000 : 1500) - Date.now()))
    return () => clearTimeout(t)
  })
</script>

<article class={{ continues, arrives }} data-id={message.id} tabindex="-1" oncontextmenu={menu} onpointerenter={() => (over = true)} onpointerleave={() => (over = false)} aria-label="{mine ? 'You' : message.from?.label ?? 'Former member'}, {clock(message.at)}">
  {#if !continues}<img class="face" src={picture(face.icon, face.kind)} alt="" decoding="sync" />{/if}
  <div class="body">
    {#if !continues}
      <header>
        <b class={{ mine }}>{mine ? 'You' : message.from?.name ?? 'Former member'}</b>
        {#if whose}<span class="whose">{whose}</span>{/if}
        <time>{clock(message.at)}</time>
        {#if message.reply_to && !thread}<button class="quote line" title="Open Thread" onclick={() => store.openThread(threadOf(message))}><Glyph name="reply" size={12} /><span class="line">{quoted ?? 'Earlier message'}{#if quoted && message.reply_to.excerpt}<em>{message.reply_to.excerpt}</em>{/if}</span></button>{/if}
      </header>
    {/if}
    {#if huge}<p class="huge">{text}</p>
    {:else}
      {#each parts as b, i}
        {#if b.kind === 'paragraph'}<p><Words text={b.text} {names} /></p>
        {:else if b.kind === 'heading'}<h3><Words text={b.text} {names} /></h3>
        {:else if b.kind === 'quote'}<blockquote><span aria-hidden="true">“</span><Words text={b.text} {names} /></blockquote>
        {:else if b.kind === 'list'}
          <ul style:--mark="{Math.max(...b.items.map(i => i.marker.length)) * 0.68}em">
            {#each b.items as item}<li style:--deep={item.depth}><span class="marker">{item.marker}</span><Words text={item.text} {names} /></li>{/each}
          </ul>
        {:else if b.kind === 'code'}<Code id="{message.id}/{i}" code={b.code} language={b.language} {opening} />
        {:else if b.header.length * (b.rows.length + 1) > mostCells}<Code id="{message.id}/{i}" code={[b.header, ...b.rows].map(r => r.join('  ')).join('\n')} language="text" {opening} />
        {:else}
          <div class="table"><table>
            <thead><tr>{#each b.header as cell, i}<th style:text-align={b.edges[i]}><Words text={cell} {names} /></th>{/each}</tr></thead>
            <tbody>{#each b.rows as row}<tr>{#each row as cell, i}<td style:text-align={b.edges[i]}><Words text={cell} {names} /></td>{/each}</tr>{/each}</tbody>
          </table></div>
        {/if}
      {/each}
    {/if}
    {#if long}<button class="all" onclick={() => { opening(); store.opened.add(message.id) }}><b>Show All</b> {message.text.length.toLocaleString()} characters</button>{/if}
    {#if message.files}<Files {message} {thread} />{/if}
    {#if message.failed}
      <div class="failed"><span>Not sent. {message.failed}</span><button onclick={() => store.again(message)}>Try Again</button><button onclick={() => store.takeBack(message)}>Delete</button></div>
    {:else if slow}<div class="waiting">Waiting to send</div>{/if}
    {#if message.reactions?.length}
      <div class="reactions">{#each message.reactions as r (r.emoji)}<span class={{ mine: r.mine }} title={list(r.by.map(a => isMe(a) ? 'You' : a.name))}>{r.emoji}{#if r.by.length > 1}<small>{r.by.length}</small>{/if}</span>{/each}</div>
    {/if}
    {#if !thread && (message.replies?.count || message.replies?.failed)}<Summary {chat} replies={message.replies} open={() => store.openThread(threadOf(message))} />{/if}
  </div>
  {#if over && answer}<button class="answer" title="Reply in Thread" aria-label="Reply in Thread" onmousedown={e => e.preventDefault()} onclick={answer}><Glyph name="reply" size={16} /></button>{/if}
</article>

<style>
  article { display: flex; gap: var(--gutter); padding: 2px 0; margin-top: 11px; position: relative; font-size: var(--t-message); line-height: 1.45; user-select: text; -webkit-user-select: text; }
  article.continues { margin-top: 0; padding-left: calc(var(--icon) + var(--gutter)); }
  /* The one the keyboard is on. Wider than the words, so they don't move. */
  article:focus::before { content: ''; position: absolute; inset: -4px -10px; background: var(--code); border-radius: var(--row); z-index: -1; }
  article:focus { outline: 0; }
  article:focus :global(.block) { background: color-mix(in srgb, var(--code), var(--ink) 6%); }
  .face { width: var(--icon); height: var(--icon); flex: none; margin-top: 2px; }
  .body { flex: 1; min-width: 0; display: grid; grid-template-columns: minmax(0, 1fr); gap: 7px; justify-items: stretch; align-content: start; }
  header { display: flex; flex-wrap: wrap; align-items: baseline; gap: 6px; margin-bottom: -5px; min-width: 0; }
  header b { font-weight: 600; white-space: nowrap; }
  header .mine { color: var(--accent); }
  .whose { font-size: var(--t-second); color: var(--secondary); white-space: nowrap; }
  time { font-size: var(--t-detail); color: var(--secondary); white-space: nowrap; }
  .quote { display: flex; align-items: center; gap: 4px; align-self: center; font-size: var(--t-second); color: var(--secondary); max-width: 320px; }
  .quote em { font-style: normal; margin-left: 5px; }
  .huge { white-space: pre-wrap; overflow-wrap: anywhere; }
  .all { justify-self: start; font-size: var(--t-detail); color: var(--secondary); } .all b { font-size: var(--t-control); font-weight: 500; color: var(--accent); margin-right: 6px; }
  h3 { font-size: var(--t-heading); font-weight: 600; }
  blockquote { display: flex; color: var(--secondary); }
  blockquote > span { width: 1.15em; flex: none; font-size: 1.3em; line-height: 1.1; font-weight: 600; margin-right: -0.25em; }
  ul { list-style: none; padding: 0; display: grid; gap: 4px; }
  li { display: flex; gap: 8px; padding-left: calc(var(--deep) * 1.2em); }
  .marker { color: var(--secondary); min-width: var(--mark); text-align: right; font-variant-numeric: tabular-nums; flex: none; }
  .table { overflow-x: auto; scrollbar-width: none; }
  table { border-collapse: collapse; }
  th { font-weight: 600; } th, td { padding: 6px 20px 6px 0; vertical-align: top; max-width: 320px; } td { border-top: 1px solid var(--divider); }
  small { font-size: var(--t-detail); }
  .failed { display: flex; flex-wrap: wrap; gap: 2px 12px; font-size: var(--t-second); color: var(--alert); } .failed button { color: var(--accent); }
  .waiting { font-size: var(--t-second); color: var(--secondary); }
  .reactions { margin-bottom: 4px; display: flex; flex-wrap: wrap; gap: 4px 12px; color: var(--secondary); }
  .reactions span { display: flex; align-items: center; gap: 5px; height: 20px; font-size: var(--t-control); }
  .reactions .mine { color: var(--accent); }
  .answer { position: absolute; right: 0; bottom: -2px; width: 30px; height: 28px; display: grid; place-items: center; color: var(--secondary); }
  .answer:hover { background: var(--control); color: var(--ink); }
  .arrives { animation: arrive 0.18s ease-out; }
  @keyframes arrive { from { opacity: 0.15; transform: translateY(9px); } }
</style>
