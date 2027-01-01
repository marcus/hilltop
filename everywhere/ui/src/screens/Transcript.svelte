<script lang="ts">
  import { answerTo } from '../lib/choices'
  import { copied } from '../lib/clipboard'
  import { flushSync, tick, untrack } from 'svelte'
  import { countOf, dayName, isActive, isMe, isTalk, list, looksAgain, others, overlooked, placeOf, sameDay, threadOf } from '../lib/chats'
  import { pulls } from '../lib/finger'
  import { folding } from '../lib/found'
  import { faceOf, idOf, picture } from '../lib/icons'
  import { Rows, still as less } from '../lib/motion'
  import { phone } from '../lib/phone'
  import { soughtIn } from '../lib/sought'
  import { store, type Landing } from '../lib/store.svelte'
  import type { Chat, Message as Said } from '../lib/types'
  import type Composer from './Composer.svelte'
  import Dots from './Dots.svelte'
  import Faces from './Faces.svelte'
  import Message from './Message.svelte'
  import Glyph from './Glyph.svelte'
  import NewReplies from './NewReplies.svelte'
  import Popover from './Popover.svelte'

  let { chat, thread, shown, beside = false, write, composer }: { chat: Chat; composer?: Composer; thread?: string; shown: boolean; beside?: boolean; write: () => void } = $props()

  const place = $derived(placeOf(chat.id, thread))
  const talk = $derived(store.messages.get(place) ?? [])
  /** The message before each. Looked up, so that drawing more above asks nothing of the ones already there. */
  const prior = $derived(new Map(talk.map((m, i) => [m.id, talk[i - 1]])))
  const from = $derived(store.newFrom.get(place))
  // The newest messages come first, so that a chat is there at once. The ones above follow a moment later.
  let whole = $state(false)
  const heading = $derived(store.heading?.place === place ? store.heading : undefined), hasLater = $derived(!!store.hasLater.get(place))
  // A phone draws a few more with every picture, so that a thumb never waits for all of them at once.
  const few = 24, every = 1e9
  let most = $state(untrack(() => store.places.has(place)) ? every : few)
  const skipped = $derived(heading ? 0 : phone ? Math.max(0, talk.length - most) : whole || store.places.has(place) ? 0 : Math.max(0, talk.length - few))
  $effect(() => {
    if (untrack(() => whole)) return
    let later = 0
    const wait = shown ? 30 : 200, frame = requestAnimationFrame(() => { later = window.setTimeout(() => { whole = true; grow() }, wait) })
    return () => { cancelAnimationFrame(frame); clearTimeout(later) }
  })
  let growing = 0
  function grow() {
    if (!phone || growing || !skipped || !shown || !box || box.scrollTop > box.clientHeight * 3) return
    growing = requestAnimationFrame(() => { growing = 0; most += 12; void tick().then(grow) })
  }
  $effect(() => { if (phone && !shown && untrack(() => !store.places.has(place))) most = few })
  // What belongs at the end waits for the end.
  const replying = $derived(hasLater ? [] : store.replying(chat, thread))
  // The newest few threads with something new. The last message says so itself.
  const news = $derived(thread || hasLater || !isActive(chat) ? [] : (store.unreadThreads.get(chat.id) ?? []).filter(m => threadOf(m) !== store.threads[chat.id] && m.id !== talk.findLast(isTalk)?.id).slice(0, 3))
  const unread = $derived(thread ? !!talk[0]?.replies?.unread : chat.unread > 0)
  const seen = $derived.by(() => {
    if (hasLater || thread && talk.length < 2) return []
    const last = talk.findLast(isTalk)
    if (!last?.from?.mine || !last.seen_by_refs) return []
    const ids = new Set(last.seen_by_refs.map(idOf))
    return others(chat).filter(m => ids.has(idOf(m)))
  })
  // Looks once more when a message has waited a minute for an agent it names. No event comes then.
  let clock = $state(Date.now())
  const isOffline = $derived(chat.offline === true || (chat.server ? store.offline.has(chat.server) : store.offline.size > 0))
  const unseen = $derived(hasLater ? undefined : overlooked(chat, talk, Math.max(clock, store.now), isOffline, thread ? undefined : id => store.messages.get(placeOf(chat.id, id))))
  const editing = $derived(store.editing[place])
  const hello = $derived(shown && !thread ? composer?.hello() : undefined)
  let help = $state<{ anchor: HTMLButtonElement; message: string }>()
  $effect(() => { if (!shown || !unseen?.help || help?.message !== unseen.message) help = undefined })
  $effect(() => {
    void talk; void chat; void isOffline
    const now = Date.now()
    clock = now
    const next = looksAgain(chat, talk, now)
    if (next === undefined) return
    const t = setTimeout(() => (clock = Date.now()), Math.max(0, next - now) + 100)
    return () => clearTimeout(t)
  })
  // Someone going on keeps their name, unless it's the reply under the message that started the thread.
  const goesOn = (m: Said, before?: Said) => !!before && (thread ? before.id !== thread : !m.reply_to && !before.replies) && isTalk(before) && !m.edited && !!m.from && !!before.from && idOf(before.from) === idOf(m.from) && m.at - before.at < 300_000 && sameDay(m.at, before.at) && !firstNew(m, before)
  const firstNew = (m: Said, before?: Said) => from !== undefined && !!before && !(thread && before.id === thread) && (m.pos ?? 0) > from && (before.pos ?? Infinity) <= from

  // Where someone is: at the end, or at a message that stays where it is while things around it change.
  let box = $state<HTMLElement>(), inside = $state<HTMLElement>()
  let atEnd = $state(true), under = $state(false)
  // The last lines nearly show. On a phone the button that goes there would only cover them, unless something is new.
  let nearly = $state(false)
  let gliding = 0, put = -1, up = -1000, size = ''
  const sizeNow = () => box!.offsetWidth + ' ' + box!.offsetHeight
  // WebKit paints several screens' worth of anything that can scroll, which takes twice as long.
  // So a chat only starts to scroll a moment after it's on screen, or when someone turns the wheel.
  let still = $state(!phone)
  $effect(() => {
    if (phone) return
    if (!shown) { still = true; return }
    const t = setTimeout(() => (still = false), 250)
    return () => clearTimeout(t)
  })

  /** The first turn of the wheel counts as well. WebKit says that it scrolled a moment later, and until then nothing may take it back. */
  function turned(e: WheelEvent) {
    if (e.deltaY < 0) { up = performance.now(); gliding = 0 }
    if (!still) return
    flushSync(() => (still = false))
    box!.scrollTop += e.deltaY
    moved()
  }

  function settle() {
    if (!box || !shown) return
    size = sizeNow()
    const left = store.places.get(place)
    if (!left) {
      if (gliding || performance.now() - up < 100) return
      if (box.scrollHeight - box.scrollTop - box.clientHeight > 0.5) box.scrollTop = box.scrollHeight
      put = box.scrollTop
      return
    }
    const row = box.querySelector<HTMLElement>(`[data-id="${left.id}"]`)
    const by = row && row.getBoundingClientRect().top - box.getBoundingClientRect().top - left.down
    // Moving it by nothing would still stop a finger's throw.
    if (by && Math.abs(by) > 0.5) box.scrollTop += by
  }
  function moved() {
    if (!box || !shown) return
    under = box.scrollTop > 4
    const left = box.scrollHeight - box.scrollTop - box.clientHeight, end = left <= 2 && !hasLater
    nearly = phone && left < 120 && !hasLater
    if (gliding && !end) return
    // WebKit scrolled it because the window has another size. Nobody went anywhere.
    if (size !== sizeNow()) { settle(); return }
    // Where settle() left it. Nobody went anywhere: something grew before the scrolling was heard of.
    if (!end && atEnd && !store.places.has(place) && box.scrollTop === put) { settle(); return }
    if (end) store.places.delete(place); else { rows?.rest(); mark() }
    if (end !== atEnd) { atEnd = end; store.scrolled(place, end) }
    // What comes next is there before anyone gets to it, either way. In a thread the first message stays, so there it's asked for.
    if (hasLater && left < box.clientHeight * 2) void fetch(() => store.later(place))
    else if (!thread && !end && (phone ? skipped < few && box.scrollTop < box.clientHeight * 4 : !skipped && box.scrollTop < box.clientHeight) && store.hasEarlier.get(place)) void fetch(() => store.earlier(place))
    grow()
  }
  let fetching = false
  async function fetch(more: () => Promise<void>) { if (fetching) return; fetching = true; try { await more() } catch { /* Scrolling on tries again. */ } finally { fetching = false } }
  /** Remembers the first message that begins on screen. */
  function mark(id?: string) {
    const top = box!.getBoundingClientRect().top, rows = box!.querySelectorAll<HTMLElement>('[data-id]')
    let low = 0, high = rows.length - 1
    if (id) low = [...rows].findIndex(r => r.dataset.id === id)
    else while (low < high) { const mid = (low + high) >> 1; if (rows[mid]!.getBoundingClientRect().top < top) low = mid + 1; else high = mid }
    const row = rows[low]
    if (row) store.places.set(place, { id: row.dataset.id!, down: row.getBoundingClientRect().top - top })
  }

  // It stays set when the tint has gone.
  const lit = $derived(store.landed?.place === place && performance.now() - store.landed.at! < 1700 ? store.landed : undefined)
  // What was there makes room for what comes. Only at the end: further up, nothing moves under someone who is reading.
  let here = false, over = $state<HTMLElement>(), rows: Rows | undefined, dots: { row: number; line: number } | undefined
  $effect(() => { rows = new Rows(box!, inside!, over!) })
  const comes = (m: Said) => { const a = store.arrival; return a?.id !== m.id || performance.now() - a.at > 180 ? undefined : a.from === 'someone' || a.from === 'dots' ? a.from : a.from.place === place ? 'box' : 'someone' }
  $effect.pre(() => {
    void talk; void replying; void seen; void news; void unseen; void editing
    untrack(() => {
      if (!shown || !here || !atEnd || heading || hasLater || !box) return
      const row = box.querySelector<HTMLElement>('.replying'), top = box.scrollTop
      dots = row ? { row: row.offsetTop - top, line: row.querySelector('p')!.offsetTop - top } : undefined
      rows?.look()
    })
  })
  /** Once all of it is in its place, the message box as well, and before any of it is drawn. */
  function glide() {
    if (!rows?.looked) return
    if (!shown || !atEnd || heading || hasLater || !box) { rows.forget(); return }
    settle()
    const last = talk.at(-1), how = last && comes(last), row = how && box.querySelector<HTMLElement>(`article[data-id="${last!.id}"]`), from = store.arrival?.from
    if (!row) rows.settle(); else rows.settle(row, how === 'dots' ? row.classList.contains('continues') ? dots?.line : dots?.row : undefined, how === 'box' && typeof from === 'object' ? from : undefined)
  }

  // Coming here, new words or another width. All of it is in place before anything is drawn.
  $effect(() => {
    void talk; void skipped; void replying; void seen; void from; void news; void unseen; void editing
    if (!shown) { here = false; gliding = 0; return }
    untrack(() => {
      if (!here) { here = true; atEnd = !store.places.has(place) }
      settle(); under = box!.scrollTop > 4
      queueMicrotask(glide)
    })
  })
  $effect(() => {
    const watch = new ResizeObserver(() => settle())
    watch.observe(box!); watch.observe(inside!)
    return () => watch.disconnect()
  })
  // Your own words always come into view. Someone else's don't pull you away from what you're reading.
  $effect(() => { const { places } = store.sends; untrack(() => { if (!shown || !places.includes(place)) return; if (atEnd) settle(); else toEnd() }) })

  // Someone was sent to a message, which is loaded by now. It begins near the top, with a little of what came before, and always at the same height.
  $effect(() => { const to = heading; if (to && shown) untrack(() => void land(to)) })
  async function land(to: Landing) {
    most = every; store.heading = undefined; gliding = 0
    const row = () => box?.querySelector<HTMLElement>(`article[data-id="${to.id}"]`), find = (begins: boolean) => { const r = row(); return r && to.words ? soughtIn(r, to.words, begins) : undefined }
    const m = talk.find(m => m.id === to.id), file = m?.files?.find(f => f.name === to.words)
    const its = file && row()?.querySelector<HTMLElement>(`[data-file="${file.id}"]`)
    let spot = its ? { line: its.getBoundingClientRect(), part: its } : find(true)
    // The words may be further down in something long that shows only its beginning.
    for (let i = 0; i < 2 && !spot && m && to.words; i++) {
      for (const id of folding(m, to.words)) store.opened.add(id)
      await tick()
      spot = find(true)
    }
    spot ??= find(false)
    const it = row()
    if (!it || !box || !shown) return
    if (to.unseen && !hasLater) {
      store.places.delete(place); settle()
      if (it.getBoundingClientRect().top >= box.getBoundingClientRect().top) { moved(); return }
    }
    const top = it.getBoundingClientRect().top, deep = spot ? spot.line.top - top : 0, part = spot?.part.getBoundingClientRect(), tall = it.offsetHeight > 400
    store.places.set(place, { id: to.id, down: deep + 120 > box.clientHeight - 60 ? box.clientHeight * 0.4 - deep : 120 })
    settle(); moved()
    store.landed = { ...to, at: performance.now(), part: tall && part ? { top: part.top - top, height: part.height } : undefined }
  }

  // A message pulled to the left is answered in its thread.
  const pull = (row: HTMLElement, way: -1 | 1) => {
    const m = way < 0 && editing !== row.dataset.id && !row.querySelector('.writing :focus') && talk.find(m => m.id === row.dataset.id), go = m && answerTo(chat, m, thread)
    return go ? { icon: 'reply' as const, go } : undefined
  }

  async function toEnd() {
    if (!box) return
    if (hasLater) { await store.toNewest(place); await tick() }
    store.places.delete(place)
    if (less()) { settle(); return }
    // From no further away than one screen, however long the chat is.
    box.scrollTop = Math.max(box.scrollTop, box.scrollHeight - box.clientHeight * 2)
    const start = box.scrollTop, since = performance.now(), run = ++gliding
    const step = (t: number) => {
      if (run !== gliding || !box) return
      const p = Math.min(1, Math.max(0, t - since) / 240), end = box.scrollHeight - box.clientHeight
      box.scrollTop = start + (end - start) * (1 - (1 - p) ** 3)
      if (p < 1) requestAnimationFrame(step); else { gliding = 0; moved() }
    }
    requestAnimationFrame(step)
  }

  async function earlier() {
    const first = box?.querySelector<HTMLElement>('[data-id]')
    if (first) mark(first.dataset.id)
    await store.earlier(place)
  }

  /** Goes from message to message with the keyboard. */
  export async function step(by: number) {
    const rows = () => [...box!.querySelectorAll<HTMLElement>('article[data-id]')]
    let all = rows(), i = all.indexOf(document.activeElement as HTMLElement)
    if (i < 0) { by = 0; const bottom = box!.getBoundingClientRect().bottom; i = all.findLastIndex(r => r.getBoundingClientRect().top < bottom - 8) }
    if (i + by < 0 && store.hasEarlier.get(place)) { const id = all[0]?.dataset.id; await earlier(); await tick(); all = rows(); i = all.findIndex(r => r.dataset.id === id) }
    go(all[Math.min(Math.max(i + by, 0), all.length - 1)])
  }
  /** A page up or down, from the message box. A little of what you saw stays in sight. */
  export function turn(by: number) {
    if (!box) return
    flushSync(() => (still = false))
    box.scrollTop += by * (box.clientHeight - 96)
    moved()
  }
  // When editing starts on a message that isn't on screen, bring it into view.
  $effect(() => {
    const id = editing
    if (!id || !shown) return
    untrack(() => {
      void tick().then(() => {
        const row = box?.querySelector<HTMLElement>(`article[data-id="${id}"]`)
        if (!row || !box) return
        const r = row.getBoundingClientRect(), b = box.getBoundingClientRect()
        if (r.top < b.top + 60) { box.scrollTop -= b.top + 60 - r.top; moved() }
        else if (r.bottom > b.bottom - 12) { box.scrollTop += r.bottom - (b.bottom - 12); moved() }
      })
    })
  })
  export function focusEdit(): boolean {
    const el = box?.querySelector<HTMLElement>('.edit [contenteditable]')
    if (!el) return false
    el.focus({ preventScroll: true })
    return true
  }

  /** The message the keyboard is on, or puts it there. */
  export const on = () => box?.contains(document.activeElement) ? document.activeElement!.closest<HTMLElement>('[data-id]')?.dataset.id : undefined
  export function to(id: string) { const row = box?.querySelector<HTMLElement>(`article[data-id="${id}"]`); go(row ?? undefined); return !!row }
  export const edge = (last: boolean) => { const all = box!.querySelectorAll<HTMLElement>('article[data-id]'); go(all[last ? all.length - 1 : 0]) }
  function go(row?: HTMLElement) {
    if (!row || !box) return
    bring(row, box)
    // Now, not when the scrolling is heard of. Something arriving in between would pull it back.
    moved()
  }
  function bring(row: HTMLElement, box: HTMLElement) {
    row.focus({ preventScroll: true })
    const r = row.getBoundingClientRect(), b = box.getBoundingClientRect(), top = b.top + 64, bottom = b.bottom - 12
    if (row === box.querySelector('article[data-id]:last-of-type') && r.height < b.height) { box.scrollTop = box.scrollHeight; return }
    if (r.top < top || r.height > bottom - top) box.scrollTop -= top - r.top
    else if (r.bottom > bottom) box.scrollTop += r.bottom - bottom
  }
</script>

<div class={['holder', { shown, under, beside, over: !atEnd }]}>
  <div class={['box', { still }]} bind:this={box} onscroll={moved} onwheel={turned} {@attach phone && !thread && pulls('article', pull)} role="log" aria-label={thread ? 'Replies' : 'Messages'}>
    <div class={['inside', { thread }]} bind:this={inside} oncopy={copied}>
      {#snippet more()}{#if !skipped && store.hasEarlier.get(place)}<button class="earlier" onclick={earlier}>{thread ? 'Show Earlier Replies' : 'Show Earlier Messages'}</button>{/if}{/snippet}
      {#if !thread}{@render more()}{/if}
      {#each skipped ? talk.slice(skipped) : talk as m (m.id)}
        {const before = $derived(prior.get(m.id))}
        {#if before && !sameDay(before.at, m.at)}<div class="divider"><span>{dayName(m.at, store.now)}</span></div>{/if}
        {#if firstNew(m, before)}<div class="divider new"><span>New</span></div>{/if}
        {#if isTalk(m)}<Message {chat} message={m} {thread} continues={goesOn(m, before)} comes={comes(m)} landed={lit?.id === m.id ? lit : undefined} editing={editing === m.id} unseen={unseen?.message === m.id ? unseen : undefined} how={anchor => (help = { anchor, message: m.id })} opening={() => { mark(m.id); atEnd = false }} {turn} />
        {:else if hello?.event === m.id}
          {const face = $derived(faceOf(chat, hello.member))}
          <p class="event arrival" data-id={m.id}>
            <span>{m.text}</span>
            <button class="link" aria-label="Say Hello to {hello.member.name}" onclick={() => composer?.sayHello(m)}>
              <img src={picture(face.icon, face.kind, face.photo, store.dark)} alt="" decoding="sync" />Say Hello
            </button>
          </p>
        {:else if m.opened && m.text.endsWith(m.opened.title)}
          <p class="event" data-id={m.id}>{m.text.slice(0, -m.opened.title.length)}<button class="opened" onclick={() => store.visitOpened(m.opened!, m.chat)}>{m.opened.title}</button></p>
        {:else}<p class="event" data-id={m.id}>{m.text}</p>{/if}
        {#if thread && m.id === thread}
          {const count = $derived(Math.max(m.replies?.count ?? 0, talk.length - 1 - talk.filter(o => o.failed).length))}
          {#if count}<div class="divider count"><span>{countOf(count)}</span></div>{/if}
          {@render more()}
        {/if}
      {/each}
      {#if seen.length}
        <p class="seen" title={list(seen.map(m => m.name))} aria-label="Seen by {list(seen.map(m => m.name))}">Seen by {#each seen.slice(0, 8) as m (idOf(m))}{const f = $derived(faceOf(chat, m))}<img src={picture(f.icon, f.kind, f.photo, store.dark)} alt="" decoding="sync" />{/each}{#if seen.length > 8}+{seen.length - 8}{/if}</p>
      {/if}
      {#if news.length}<div class="news">{#each news as first (first.id)}<NewReplies {chat} {first} />{/each}</div>{/if}
      {#if replying.length}
        <div class="replying" role="status">
          <Faces {chat} size={thread ? 28 : 38} only={replying} />
          <div><b>{replying.length > 2 ? `${replying[0]!.name}, ${replying[1]!.name} and ${replying.length - 2} more` : list(replying.map(m => m.name))}</b> <span>{replying.length === 1 ? 'is replying' : 'are replying'}</span><Dots /></div>
        </div>
      {/if}
    </div>
  </div>
  <div class="lifts" bind:this={over}></div>
  {#if !atEnd && (!nearly || unread)}<button class={['latest', { new: unread }]} onclick={() => { toEnd(); if (!phone) write() }} aria-label={unread ? 'New Messages' : 'Latest'} title={unread ? 'New Messages' : 'Latest'}><Glyph name="down" size={17} /></button>{/if}
</div>

{#if help && unseen?.help}
  <Popover anchor={help.anchor} label="How to Help" close={() => (help = undefined)}>
    <p class="listening picks">{unseen.help}</p>
  </Popover>
{/if}

<style>
  /* The others stay laid out behind this one, unpainted, so that going to them only has to paint. */
  .holder { position: absolute; inset: 0; container-type: inline-size; }
  .holder.beside { right: var(--thread); }
  /* Your words come from the message box, which is after this. */
  .holder:has(> .lifts > :global(*)) { z-index: 1; }
  .lifts { position: absolute; z-index: 3; inset: 0; pointer-events: none; }
  .holder:not(.shown) { visibility: hidden; }
  /* Messages fade out under the title. Plain paint, so nothing here needs a blur. */
  .holder::before { content: ''; position: absolute; z-index: 2; inset: 0 14px auto 0; height: calc(var(--header) + 12px); pointer-events: none; opacity: 0; transition: opacity var(--quick) ease-out; background: linear-gradient(var(--page) 72%, transparent); }
  .holder::after { content: ''; position: absolute; z-index: 2; inset: auto 14px 0 0; height: 20px; pointer-events: none; opacity: 0; background: linear-gradient(transparent, var(--page)); }
  .under::before, .over::after { opacity: 1; }
  .box { height: 100%; overflow-y: auto; overflow-anchor: none; }
  .still { overflow: hidden; }
  .inside { min-height: 100%; display: flex; flex-direction: column; justify-content: flex-end; padding: var(--header) var(--side) 8px; position: relative; z-index: 0; overflow: clip; }
  /* Always, so what appears beside a message never covers a word or moves one. */
  .inside > :global(article) { padding-right: 64px; } .inside.thread > :global(article) { padding-right: 32px; }
  @container (max-width: 409px) { .inside > :global(article) { padding-right: 32px; } }
  .inside.thread { justify-content: flex-start; }
  .news { display: grid; justify-items: start; margin-top: 8px; padding-left: calc(var(--icon) + var(--gutter)); }
  .earlier { align-self: center; padding: 6px 12px; font-size: var(--t-second); font-weight: 500; color: var(--accent); }
  .divider { display: flex; align-items: center; gap: 10px; margin-top: 16px; font-size: var(--t-detail); font-weight: 500; color: var(--secondary); }
  .divider::before, .divider::after { content: ''; height: 1px; flex: 1; background: var(--divider); }
  .count.divider::before { display: none; }
  .new.divider { color: var(--accent); }
  .listening { padding: 16px; font-size: var(--t-message); line-height: 1.45; overflow-wrap: anywhere; }
  .arrival { display: flex; flex-wrap: wrap; gap: 0 12px; align-items: center; }
  .arrival button { display: flex; gap: 4px; align-items: center; padding: 2px 0; }
  .arrival img { width: 20px; height: 20px; flex: none; }
  .event { overflow-wrap: anywhere; margin-top: 12px; padding-left: calc(var(--icon) + var(--gutter)); font-size: var(--t-second); color: var(--secondary); }
  .opened { font-weight: 500; color: var(--accent); } .opened:hover { text-decoration: underline; text-underline-offset: 2px; }
  .seen { display: flex; align-items: center; gap: 4px; margin-top: 6px; padding-left: calc(var(--icon) + var(--gutter)); font-size: var(--t-detail); color: var(--secondary); }
  .seen img { width: 16px; height: 16px; } .seen img:first-of-type { margin-left: 2px; }
  .replying { display: flex; gap: var(--gutter); margin-top: 13px; font-size: var(--t-message); line-height: 1.45; }
  .replying b { font-weight: 600; } .replying span { font-size: var(--t-second); color: var(--secondary); }
  .replying, .seen { animation: appear var(--quick) ease-out; }
  @keyframes appear { from { opacity: 0; } }
  .latest { position: absolute; z-index: 3; bottom: 10px; left: calc(50% - 18px); width: 36px; height: 36px; display: grid; place-items: center; border-radius: var(--pill); background: var(--control); box-shadow: 0 0 0 1px var(--divider), 0 2px 8px rgb(0 0 0 / 0.16); animation: rise var(--quick) ease-out; }
  .latest.new { background: var(--button); color: var(--on-button); }
  @keyframes rise { from { opacity: 0; transform: translateY(7px); } }
  /* On a phone nothing appears beside a message, so its words go to the edge. Up and down scrolls, and anything to the side is for the message. */
  :global(.phone) {
    .box { touch-action: pan-y; overscroll-behavior: contain; } .inside > :global(article) { padding-right: 0; }
    .holder::before { right: 0; background: linear-gradient(var(--page) calc(100% - 14px), transparent); } .holder::after { right: 0; }
    .latest { left: auto; right: 12px; bottom: 12px; width: 48px; height: 48px; }
    /* Very large words above the keyboard can leave no room for it. */
    .holder { container: talk / size; } @container talk (max-height: 180px) { .latest { display: none; } }
    .earlier { min-height: 48px; } .divider { margin-top: 20px; }
  }
  :global(.phone.large) :is(.event, .seen, .news) { padding-left: 0; }
</style>
