<script lang="ts">
  import { tick, untrack } from 'svelte'
  import { closes } from '../lib/back'
  import { isActive, isMe, list } from '../lib/chats'
  import { idOf } from '../lib/icons'
  import { blocks, said } from '../lib/markdown'
  import { phone } from '../lib/phone'
  import { stays } from '../lib/press'
  import { changes, chosenIn, canAnswer, doesWith, draftOf, footOf, inThread, marksOf, namesIn, invited, nextOpen, partOf, toSend, wentWith, wordsOf } from '../lib/questions'
  import { questions } from '../lib/questions.svelte'
  import { store } from '../lib/store.svelte'
  import type { Chat, Message, Question } from '../lib/types'
  import Asked from './Asked.svelte'
  import Blocks from './Blocks.svelte'
  import Glyph from './Glyph.svelte'
  import Said from './Said.svelte'
  import Words from './Words.svelte'
  import Writing from './Writing.svelte'

  /** A question, in place of the words that say the same. Several on one card are each drawn like one, and have one last line together. */
  let { chat, message, question: q, thread, names, opening, turn }: { chat: Chat; message: Message; question: Question; thread?: string; names: string[]; opening: () => void; turn: (by: number) => void } = $props()

  const can = $derived(canAnswer(chat, message)), draft = $derived(can ? questions.draft(message) : undefined), ending = $derived(draft?.closes === true)
  const choices = $derived(q.choices ?? []), marks = $derived(q.closed ? chosenIn(q.closed) : marksOf(q, draft))

  // Words. Without choices there is nothing else to answer with, so the field is there from the start.
  /** It was closed while you were writing. */
  const left = $derived(q.closed && isActive(chat) ? questions.draft(message) : undefined), late = $derived(left?.text)
  const parts = $derived((q.questions ?? []).map((_, n) => {
    const one = partOf(q, n), own = draftOf(draft, n), late = left?.each?.[n]?.text, open = can && !ending && (invited(q) || !!draft)
    const writing = late !== undefined || open && (!!own || !one.choices?.length && !one.mine)
    return { q: one, marks: q.closed ? chosenIn(one.closed) : marksOf(one, own), writing, waits: open && !writing && (!one.mine || one.mine.pass), text: late ?? wordsOf(one, own) }
  })), several = $derived(parts.length > 0)
  const isLate = $derived(late !== undefined || several && !!left?.each)
  const bare = $derived(can && !several && !choices.length && !q.mine), writing = $derived(several ? draft?.text !== undefined : !!draft || bare), send = $derived(can ? toSend(q, draft) : undefined)
  const answered = $derived(!!q.mine && !q.mine.pass), changing = $derived(several && changes(q, draft)), count = $derived(ending ? 0 : send?.each?.length ?? 0)
  let fields = $state<Record<string, Writing | undefined>>({})
  /** The field that takes the keyboard. */
  let asked = $state<number | 'card'>()
  let card = $state<HTMLElement>()
  const finish = () => { for (const f of Object.values(fields)) f?.finish() }
  /** Brings the field and its button into view, and leaves the keyboard where it is. With several, only the field: the button is for all of them. */
  const come = (part?: number) => void tick().then(() => requestAnimationFrame(() => (part === undefined ? card?.querySelector('.foot') : card?.querySelectorAll('.part')[part]?.querySelector('.field'))?.scrollIntoView({ block: 'nearest', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' })))
  // On a phone the keyboard would cover the choices, which you may want to change.
  function open(part?: number) { asked = !phone || !q.mine?.choices ? part ?? 'card' : undefined; questions.open(message, part); come(part) }
  function change() {
    if (!several) { open(); return }
    asked = phone ? undefined : q.mine?.each?.length ? q.mine.each[0]!.question - 1 : 'card'
    questions.reopen(message)
  }
  function cancel() { asked = undefined; questions.cancel(message); store.asked++ }
  /** Esc in a field. */
  function stop(part?: number) { if (!several || ending) cancel(); else { asked = undefined; questions.stop(message, part); store.asked++ } }
  function answer() { finish(); void tick().then(() => { if (!send) return; questions.send(message, thread); asked = undefined; store.asked++ }) }
  /** Return sends a card with several once there is something for each. Before that it goes on to the next field that is empty. */
  function enter(part?: number) {
    if (!several || ending) { answer(); return }
    finish(); void tick().then(() => {
      const next = nextOpen(q, draft, part)
      if (next === undefined) answer(); else if (next !== 'none') fields[next]?.focus()
    })
  }
  function press(i: number, part?: number) { if (!can) return; finish(); const first = part === undefined ? !writing : !ending && !parts[part]!.writing; questions.press(message, i, part); if (first) come(part) }
  function sendInThread() { finish(); void tick().then(() => { void questions.sendInThread(message, thread); asked = undefined; store.asked++ }) }
  function discard() { questions.discard(message); asked = undefined; store.asked++ }
  if (phone) $effect(() => {
    if (several ? changing || ending : asked && writing && (choices.length || q.mine)) return closes(cancel)
    if (several && typeof asked === 'number' && parts[asked]?.writing) { const part = asked; return closes(() => stop(part)) }
  })
  // The menu opened it to be closed.
  $effect(() => { if (ending) untrack(() => { asked = 'card'; void tick().then(() => { if (!phone) fields.card?.focus() }) }) })
  $effect(() => { if (q.closed) untrack(() => questions.ended(message)) })

  const foot = $derived(footOf(q)), went = $derived(q.closed ? wentWith(q) : '')
  const says = $derived(ending ? 'How it ended' : late === undefined && marks.length ? 'Add a note' : several ? 'About all of it' : 'Your answer')
  const whole = $derived(several ? (q.answers ?? []).filter(a => a.text && !(writing && isMe(a.from) && !ending)) : [])
  /** Something is said about all of them. */
  const wide = $derived(writing || !!whole.length || late !== undefined)
  // Waiting is only worth a word when it takes a moment, and a message that waits itself says so already.
  let slow = $state(false)
  $effect(() => { if (!q.pending || !isActive(chat) || message.pending) return; const t = setTimeout(() => (slow = true), 600); return () => { clearTimeout(t); slow = false } })
</script>

{#snippet ended(id: string, went: string, text = '')}
  {const last = $derived(text ? blocks(text) : [])}
  <div class="ended">
    <p>{#if went}<b>{went}</b>{' '}{/if}{#if last[0]?.kind === 'paragraph'}<Words text={last[0].text} {names} />{/if}</p>
    {#if text && (last.length > 1 || last[0]?.kind !== 'paragraph')}<Blocks {id} text={last[0]?.kind === 'paragraph' ? text.slice(text.indexOf(last[0].text) + last[0].text.length).trim() : text} {names} {opening} />{/if}
  </div>
{/snippet}

<!-- The same field when it is closed meanwhile, so you can go on writing. -->
{#snippet field(text: string, says: string, part?: number)}
  {const key = $derived(part ?? 'card')}
  <!-- svelte-ignore a11y_no_static_element_interactions, a11y_click_events_have_key_events -->
  <div class="field" onclick={e => { if (e.target === e.currentTarget) fields[key]?.focus() }}>
    <Writing bind:this={fields[key]} {text} write={t => questions.write(message, t, part)} done={isLate ? sendInThread : () => enter(part)} cancel={() => stop(part)} {turn} takes={asked === key && !ending} label={part === undefined ? says : `${says}, ${said(parts[part]!.q.title)}`} {says} />
  </div>
{/snippet}

<section bind:this={card} class={['question', { closed: q.closed, several, writing: draft && (several || choices.length) || isLate }]} aria-label="{several ? `${parts.length} questions` : 'Question'}, {said(q.title)}">
  <Asked {chat} {message} question={several ? { ...q, answers: undefined } : q} {marks} {can} {press} rewriting={writing && !ending} {thread} {names} {opening} />
  {#each parts as p, n (n)}
    <section class="part" aria-label={said(p.q.title)}>
      <Asked {chat} {message} question={p.q} part={n} marks={p.marks} {can} press={i => press(i, n)} rewriting={p.writing} {thread} {names} {opening} />
      {#if p.q.closed?.text}<!-- In words alone there is no choice with a check on it. --><div class="decided">{#if !p.q.closed.choices?.length}<Glyph name="check" size={14} />{/if}{@render ended(`${message.id}/closed/${n}`, '', p.q.closed.text)}</div>{/if}
      {#if p.writing}{@render field(p.text, !q.closed && p.marks.length ? 'Add a note' : 'Your answer', n)}
      {:else if p.waits}<button class="link instead" onclick={() => open(n)}>Answer in Words</button>{/if}
    </section>
  {/each}
  {#if several && wide}<hr />{/if}
  {#each whole as a (idOf(a.from))}<Said {chat} id="{message.id}/answer/{idOf(a.from)}" answer={a} {names} {opening} />{/each}
  {#if several && !wide}<hr />{/if}
  {#if q.closed}{@render ended(`${message.id}/closed`, went, q.closed.text)}{/if}
  {#if writing || late !== undefined}{@render field(late ?? wordsOf(q, draft), says)}{/if}
  {#if several && wide}<hr />{/if}
  {#if isLate}
    <div class="foot">
      <p>Closed while you were writing</p>
      <div class="do">
        <button class="link" onmousedown={stays} onclick={discard}>Discard</button>
        <button class="act first" disabled={!inThread(q, left)} onmousedown={stays} onclick={sendInThread}>Send in Thread</button>
      </div>
    </div>
  {:else if !q.closed}
    <div class="foot">
      <p title={foot.names.length > 5 ? list(foot.names) : undefined}>{foot.before}{#each namesIn(foot.names) as n}<b>{n.name}</b>{n.between}{/each}{foot.after}{#if foot.otherwise}If nobody answers: <Words text={foot.otherwise} {names} />{/if}{#if slow}<span class="slow">{foot.before ? ' · ' : ''}Waiting to send</span>{/if}</p>
      {#if can}
        <div class="do">
          {#if several && answered && !changing && !ending}<button class="link" onclick={change}>Change Answers</button>{/if}
          {#if several ? ending || writing || parts.some(p => p.writing) : writing}
            <!-- Pressing a choice again takes its mark away, so a first answer needs no other way back. -->
            {#if ending || (several ? changing : q.mine && draft || draft && choices.length && !marks.length)}<button class="link" onmousedown={stays} onclick={cancel}>Cancel</button>{/if}
            {#if count}<span class="count">{count} of {parts.length}</span>{/if}
            <button class="act first" disabled={!send} onmousedown={stays} onclick={answer}>{ending ? several ? 'Close Questions' : 'Close Question' : doesWith(q, send)}</button>
          {:else if !several}<button class="link" onclick={change}>{answered ? 'Change Answer' : 'Answer in Words'}</button>{/if}
        </div>
      {/if}
    </div>
  {/if}
</section>

<style>
  .question { container: question / inline-size; width: 100%; max-width: 46em; margin: 2px 0 6px; padding: 14px 14px 10px; display: grid; grid-template-columns: minmax(0, 1fr); gap: 10px; border-radius: var(--row); background: var(--code); }
  /* One of several, under a line. */
  .part { display: grid; grid-template-columns: minmax(0, 1fr); gap: 10px; margin-top: 4px; padding-top: 14px; border-top: 1px solid var(--divider); } hr { width: 100%; height: 1px; margin: 4px 0 0; border: 0; background: var(--divider); }
  .several > :global(h3) { font-size: calc(var(--t-heading) * 1.2); }
  .decided { display: flex; gap: 6px; color: var(--ink); } .decided > :global(svg) { flex: none; margin-top: 2px; }
  .field { padding: 8px 12px; display: grid; grid-template-columns: minmax(0, 1fr); gap: 6px; border-radius: var(--block); background: var(--page); box-shadow: inset 0 0 0 1px var(--divider); cursor: text; } .field:focus-within { box-shadow: inset 0 0 0 1px var(--outline); }
  /* As high as the field that takes its place. */
  .instead { justify-self: start; min-height: calc(16px + 1.45 * var(--t-message)); font-size: var(--t-control); }
  /* As high with a button as without, so that one can come and go. */
  .foot { display: flex; flex-wrap: wrap; align-items: baseline; gap: 2px 16px; min-height: 28px; font-size: var(--t-second); color: var(--secondary); line-height: 1.4; }
  .foot p { flex: 1 1 16em; min-width: 0; padding: 5px 0; overflow-wrap: anywhere; } .foot b { font-weight: 600; color: var(--ink); } .slow { animation: come var(--quick) ease-out; } @keyframes come { from { opacity: 0; } }
  .do { margin-left: auto; display: flex; flex-wrap: wrap; align-items: center; gap: 4px 12px; font-size: var(--t-control); } .do .act { min-height: 28px; padding: 3px 14px; } .do .link { min-height: 28px; } .several > .foot > .do { align-items: baseline; } .count { font-size: var(--t-second); font-variant-numeric: tabular-nums; }
  .ended { display: grid; grid-template-columns: minmax(0, 1fr); gap: 7px; font-size: var(--t-second); color: var(--secondary); line-height: 1.4; padding-bottom: 4px; --code: var(--page); } .ended b { font-weight: 600; color: var(--ink); } .ended p:empty { display: none; }

  :global(.phone) {
    .question { padding: 14px 12px 8px; } .field { padding: 11px 12px; }
    .field > :global(.bar) { margin: 0 -12px -6px; } .field:not(:focus-within) > :global(.bar) { display: none; }
    .part .field { min-height: 48px; align-content: center; }
    .foot { min-height: 48px; } .foot p { flex-basis: auto; padding: 4px 0; } .do { margin-left: 0; } .do :is(.act, .link) { min-height: 48px; } .do .act { padding: 8px 20px; }
    /* The button is right under the field, where it can be seen above the keyboard. */
    :is(.writing, .several) .do { margin-left: auto; } .writing:not(.closed) .foot p { display: none; }
  }
</style>
