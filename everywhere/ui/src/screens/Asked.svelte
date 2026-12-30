<script lang="ts">
  import { isMe, list } from '../lib/chats'
  import { isPicture } from '../lib/files'
  import { partKey } from '../lib/found'
  import { faceOf, idOf, picture as iconOf } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import { said } from '../lib/markdown'
  import { stays } from '../lib/press'
  import { type Placed } from '../lib/questions'
  import type { Attachment, Chat, Choice, Message, Question } from '../lib/types'
  import Blocks from './Blocks.svelte'
  import FileRow from './FileRow.svelte'
  import Files from './Files.svelte'
  import Glyph from './Glyph.svelte'
  import Picture from './Picture.svelte'
  import Said from './Said.svelte'
  import Words from './Words.svelte'

  /** What is asked, the choices, and what people answered. `part` is one of several questions on a card. `rewriting` leaves out your own words, which are in the field. */
  let { chat, message, question: q, part, marks, can, press, rewriting, thread, names, opening }: { chat: Chat; message: Message; question: Question; part?: number; marks: number[]; can: boolean; press: (i: number) => void; rewriting: boolean; thread?: string; names: string[]; opening: () => void } = $props()

  const key = $derived(partKey(message, part)), choices = $derived(q.choices ?? []), many = $derived(q.several === true)
  const asker = $derived(!message.from ? undefined : isMe(message.from) ? 'You suggest' : `${message.from.name} suggests`)
  const fileOf = (id?: string) => message.files?.find(f => f.id === id)
  const shows = (f?: Attachment) => f && isPicture(f) && !f.gone ? f : undefined
  const pictures = $derived(choices.map(o => shows(fileOf(o.file)))), drawn = $derived(pictures.some(p => p))
  /** All at one shape, so that they can be compared: the tallest one's, within reason. */
  const shape = $derived(Math.min(1.6, Math.max(0.8, Math.min(...pictures.flatMap(p => p ? [p.width! / p.height!] : [])))))

  // Icons get their room before anyone has answered, so that nothing moves when they come.
  const room = $derived(Math.min(3, Math.max(q.asked, ...choices.map(o => o.by?.length ?? 0))))
  const chose = (o: Choice, you = 'you') => list((o.by ?? []).map(a => isMe(a) ? you : a.label))
  const spoken = (o: Choice, i: number) => [said(o.text), o.suggested && asker ? `${asker} this` : '', o.about ? said(o.about) : '', q.closed && marks.includes(i) ? 'Decided' : '', o.by?.length ? `Chosen by ${chose(o)}` : ''].filter(Boolean).join('. ')
  const words = $derived((q.answers ?? []).filter(a => a.text))
</script>

{#snippet placed(all: Placed[])}
  {const found = $derived(all.flatMap(p => fileOf(p.id) ?? []))}
  <div class="placed"><Files {message} files={found} {thread} words={f => all.find(p => p.id === f.id)?.words} /></div>
{/snippet}

{#if part === undefined}<h3><Words text={q.title} {names} /></h3>{:else}<h4><Words text={q.title} {names} /></h4>{/if}
{#if part !== undefined && many && choices.length}<p class="hint">Choose as many as you like</p>{/if}
{#if q.body}<div class="body"><Blocks id={key} text={q.body} {names} {opening} {placed} /></div>{/if}
{#if choices.length}
  <div class={['choices', { closed: q.closed, drawn, two: choices.length === 2 || choices.length === 4 }]} role="group" aria-label={many ? 'Choose as many as you like' : 'Choices'}>
    {#each choices as o, i (i)}
      {const on = $derived(marks.includes(i))}{const pic = $derived(pictures[i])}{const file = $derived(pic ? undefined : fileOf(o.file))}
      <!-- Any part of it answers, but for the picture and a link, which open. -->
      <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
      <div class={['choice', { on, pic, can }]} data-chose={o.by?.length ? `Chosen by ${chose(o)}` : undefined} onmousedown={e => { if (!(e.target as Element).closest('a, .shot, .file')) stays(e) }} onclick={e => { if (!(e.target as Element).closest('a, .shot, .file, .block')) press(i) }}>
        <button class="press" role={many ? 'checkbox' : undefined} aria-checked={many ? on : undefined} aria-pressed={many ? undefined : on} aria-disabled={!can} aria-label={spoken(o, i)}></button>
        {#if pic}<div class="shot" style:--shape={shape}><Picture file={pic} {message} {thread} words={said(o.text)} choice={i} {part} /></div>{/if}
        {#if q.closed ? marks.length && !pic : !pic || many}<span class={['mark', { many }]} aria-hidden="true">{#if q.closed ? on : on && many}<Glyph name="check" size={14} />{/if}</span>{/if}
        <div class="says">
          <b class="name"><Words text={o.text} {names} />{#if pic && q.closed && on}<Glyph name="check" size={14} />{/if}</b>
          {#if o.about}<div class="about"><Blocks id="{key}/about/{i}" text={o.about} {names} {opening} /></div>{/if}
          {#if o.suggested && asker}<div class="about">{asker} this</div>{/if}
          {#if file}<div class="file"><FileRow {file} {message} /></div>{/if}
        </div>
        <span class="by" style:--room={room} title={chose(o, 'You') || undefined} aria-hidden="true">
          {#each (o.by ?? []).slice(0, (o.by?.length ?? 0) > 3 ? 2 : 3) as a (idOf(a))}{const f = $derived(faceOf(chat, a))}<img src={iconOf(f.icon, f.kind, f.photo, store.dark)} alt="" decoding="sync" />{/each}{#if (o.by?.length ?? 0) > 3}<small>+{o.by!.length - 2}</small>{/if}
        </span>
      </div>
    {/each}
  </div>
{/if}
{#each words as a (idOf(a.from))}{#if !(rewriting && isMe(a.from))}<Said {chat} id="{key}/answer/{idOf(a.from)}" answer={a} {names} {opening} />{/if}{/each}

<style>
  /* Sizes that decide what fits beside what grow with the words. */
  h3 { font-size: var(--t-heading); font-weight: 600; line-height: 1.35; } h4 { font-size: var(--t-message); font-weight: 600; line-height: 1.35; }
  .hint { margin-top: -6px; font-size: var(--t-second); line-height: 1.4; color: var(--secondary); }
  .body { display: grid; grid-template-columns: minmax(0, 1fr); gap: 7px; --code: var(--page); } :is(h3, h4) + .body { margin-top: -4px; }
  .placed { display: grid; gap: 7px; }

  .choices { display: grid; grid-template-columns: minmax(0, 1fr); gap: 6px; }
  .choice { position: relative; min-width: 0; display: flex; align-items: center; gap: 12px; padding: 9px 12px; border-radius: var(--block); background: var(--page); }
  /* The line lies over the picture and takes no room, so a choice never moves by being chosen. */
  .choice::after { content: ''; position: absolute; inset: 0; border-radius: inherit; box-shadow: inset 0 0 0 1px var(--divider); pointer-events: none; }
  .can.choice:hover { background: color-mix(in srgb, var(--page), var(--accent) 5%); } .can.choice:has(> .press:active) { background: color-mix(in srgb, var(--page), var(--accent) 9%); }
  .on.choice::after { box-shadow: inset 0 0 0 2px var(--accent); } .on .name { color: var(--accent); }
  .press { position: absolute; inset: 0; border-radius: inherit; }
  .mark { width: 18px; height: 18px; flex: none; display: grid; place-items: center; border-radius: 50%; box-shadow: inset 0 0 0 1.5px var(--outline); pointer-events: none; color: var(--on-button); }
  .mark.many { border-radius: calc(5px * var(--round)); } .on .mark { background: var(--button); box-shadow: none; }
  .on .mark:not(.many)::before { content: ''; width: 8px; height: 8px; border-radius: 50%; background: var(--on-button); }
  .says { flex: 1; min-width: 0; display: grid; gap: 1px; line-height: 1.35; position: relative; pointer-events: none; } .says :global(:is(a, .file, .block)) { pointer-events: auto; }
  .name { font-weight: 600; } .name > :global(svg) { display: inline-block; margin-left: 5px; vertical-align: -1px; }
  .about { display: grid; grid-template-columns: minmax(0, 1fr); gap: 4px; font-size: var(--t-second); color: var(--secondary); } .file { margin-top: 6px; }
  .by { position: relative; flex: none; min-width: calc(24px + (var(--room) - 1) * 17px); display: flex; align-items: center; justify-content: flex-end; }
  .by img { width: 24px; height: 24px; } .by img + img { margin-left: -7px; } .by small { margin-left: 3px; font-size: var(--t-detail); color: var(--secondary); }
  .by img { animation: come var(--quick) ease-out; } @keyframes come { from { opacity: 0; } }

  /* In a narrow place a small picture leads the row. */
  .shot { position: relative; width: 96px; flex: none; aspect-ratio: 1.6; margin: -1px 0 -1px -4px; --row: var(--item); }
  /* With room they stand side by side, three at most. The name and the icons share a line, and what is about it has the whole width. */
  @container question (min-width: 36em) {
    .drawn { grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 8px; } .drawn.two { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .drawn > .choice:not(.pic) { grid-column: 1 / -1; }
    .pic { display: grid; grid-template-columns: auto minmax(0, 1fr) auto; align-content: start; gap: 1px 0; padding: 0 0 10px; }
    .pic > .shot { grid-area: 1 / 1 / 2 / -1; width: auto; margin: 0 0 8px; aspect-ratio: var(--shape); } .pic > .shot :global(button) { border-radius: var(--block) var(--block) 0 0; }
    .pic > .mark { grid-area: 2 / 1; align-self: start; margin: calc((1.35em - 18px) / 2) -4px 0 12px; } .pic > .says { display: contents; line-height: 1.35; }
    .pic .name { grid-area: 2 / 2; padding: 0 4px 0 12px; } .pic .about { grid-column: 1 / -1; padding: 0 12px; } .pic > .by { grid-area: 2 / 3; align-self: start; height: 1.35em; padding-right: 10px; }
  }
  .name, .about { position: relative; }
  /* Without it, the icons share the line of the name, so that what is about it has the whole width. */
  @container question not (min-width: 36em) {
    .choice { display: grid; grid-template-columns: auto auto minmax(0, 1fr) auto; grid-template-rows: 1fr repeat(4, auto) 1fr; gap: 0; } .says { display: contents; line-height: 1.35; }
    .shot, .mark { grid-row: 1 / -1; align-self: center; margin-right: 12px; } .shot { grid-column: 1; } .mark { grid-column: 2; }
    .name { grid-area: 2 / 3; } .by { grid-area: 2 / 4; align-self: start; height: 1.35em; margin-left: 8px; } .about, .file { grid-column: 3 / -1; margin-top: 1px; } .file { margin-top: 6px; }
    .name + * { grid-row: 3; } .name + * + * { grid-row: 4; } .name + * + * + * { grid-row: 5; }
    .shot { width: 84px; } .by { min-width: calc(24px + (var(--room) - 1) * 12px); } .by img + img { margin-left: -12px; }
  }

  /* Closed: what was chosen keeps its weight, and the others step back. Their words can still be read. */
  .closed {
    .choice:not(.on) { background: none; &::after { box-shadow: none; } .name { color: var(--secondary); font-weight: 500; } .shot { opacity: 0.5; } .shot:hover, .shot:focus-within { opacity: 1; } }
    .on.choice::after { box-shadow: inset 0 0 0 1.5px var(--ink); } .on .name { color: var(--ink); }
    .mark { background: none; box-shadow: none; color: var(--ink); } .mark::before { display: none; }
  }

  :global(.phone) {
    .choice { min-height: 52px; } .mark { width: 22px; height: 22px; } .on .mark:not(.many)::before { width: 9px; height: 9px; }
  }
</style>
