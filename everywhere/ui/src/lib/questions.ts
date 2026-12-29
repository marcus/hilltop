import { canReact, isMe, isUnread, list, says } from './chats.ts'
import type { Destination } from './found'
import { blocks, said, type Block } from './markdown.ts'
import type { Answer, AnswerDraft, Author, Chat, Closing, Message, Question, Said, Wake } from './types'

// How a question reads and what a press on it means. The Mac and iPhone apps do the same.

/** Where a chat opens when it asks you something. Anything else that is new comes first. */
export const asksAt = (c: Chat): Destination | undefined => c.asks && (!isUnread(c) || c.last?.id === c.asks.message) ? { id: c.asks.message, chat: c.id, pos: c.asks.pos, thread: c.asks.thread, in_chat: !c.asks.thread } : undefined
export const canAnswer = (c: Chat, m: Message) => !!m.question && !m.question.closed && canReact(c, m)

// MARK: The words, with pictures among them

export interface Placed { id: string; words: string }
/** A part of what a question says, or pictures that stand together. `at` is the block it comes from. */
export type Piece = { at: number; block: Block; placed?: undefined } | { at: number; placed: Placed[]; block?: undefined }

const pictureIn = /!\[([^\]\n]*)\]\(file:([^)\n]+)\)/g
const taken = (text: string) => ({ rest: text.replace(pictureIn, '').trim(), placed: [...text.matchAll(pictureIn)].map(m => ({ id: m[2]!, words: said(m[1]!) })) })

/** Each picture is where it was put. In a list it comes after its item, and in a table after the whole of it. */
export function piecesOf(text: string): Piece[] {
  return blocks(text).flatMap((block, at): Piece[] => {
    const show = (placed: Placed[]): Piece[] => placed.length ? [{ at, placed }] : []
    if (block.kind === 'code') return [{ at, block }]
    if (block.kind === 'table') {
      const found: Placed[] = [], cell = (s: string) => { const t = taken(s); found.push(...t.placed); return t.rest }
      return [{ at, block: { ...block, header: block.header.map(cell), rows: block.rows.map(r => r.map(cell)) } }, ...show(found)]
    }
    if (block.kind === 'list') {
      const out: Piece[] = []
      let items: typeof block.items = []
      const flush = () => { if (items.length) out.push({ at, block: { kind: 'list', items } }); items = [] }
      for (const i of block.items) { const t = taken(i.text); items.push({ ...i, text: t.rest }); if (t.placed.length) { flush(); out.push(...show(t.placed)) } }
      flush()
      return out
    }
    if (block.kind !== 'paragraph') { const t = taken(block.text); return [...(t.rest ? [{ at, block: { ...block, text: t.rest } }] : []), ...show(t.placed)] }
    const out: Piece[] = []
    let from = 0, together: Placed[] = []
    // A picture at the end of a sentence leaves its full stop behind.
    const words = (s: string) => { if (!/[^\s.,;:!?)]/.test(s)) return; out.push(...show(together), { at, block: { kind: 'paragraph', text: s.trim() } }); together = [] }
    for (const m of block.text.matchAll(pictureIn)) { words(block.text.slice(from, m.index)); together.push({ id: m[2]!, words: said(m[1]!) }); from = m.index + m[0].length }
    words(block.text.slice(from))
    return [...out, ...show(together)]
  })
}

// MARK: Several on one card

/** One of several questions as one by itself, with what was said to it. Without `part` it's the whole card. */
export function partOf(q: Question, part?: number): Question {
  const one = part === undefined ? undefined : q.questions?.[part]
  if (!one) return q
  const about = (a: { each?: Said[] }) => a.each?.find(s => s.question === part! + 1)
  const here = <A extends Answer | Closing>(a: A): A => ({ ...a, each: undefined, choices: about(a)?.choices, text: about(a)?.text })
  const answers = (all: Answer[]) => all.filter(a => a.pass || about(a)).map(here)
  return { ...one, asked: q.asked, answered: q.answered, answers: answers(q.answers ?? []), mine: answers(q.mine ? [q.mine] : [])[0], closed: q.closed && here(q.closed) }
}
/** Whether someone has said something to it, and not only that they have nothing to say. */
const isAnswered = (q: Question) => !!q.mine && !q.mine.pass
const partsOf = (q: Question) => (q.questions ?? []).map((_, i) => partOf(q, i))
export const draftOf = (d?: AnswerDraft, part?: number): AnswerDraft | undefined => part === undefined ? d : d?.closes ? { ...d.each?.[part], closes: true } : d?.each?.[part]
/** The draft of the card with another one for a part of it. Nothing when nothing is left in it. */
export function drafted(d: AnswerDraft | undefined, now: AnswerDraft | undefined, part?: number): AnswerDraft | undefined {
  if (part !== undefined) {
    const { [part]: _, ...each } = d?.each ?? {}
    if (now && (now.text !== undefined || now.choices)) each[part] = { text: now.text, choices: now.choices }
    now = { ...d, each: Object.keys(each).length ? each : undefined }
  }
  return now && (now.text !== undefined || now.choices || now.closes || now.each) ? now : undefined
}
/** Everything someone answers as it is now, sent or not. */
const eachOf = (q: Question, d?: AnswerDraft): Said[] => partsOf(q).flatMap((p, i) => {
  const at = draftOf(d, i), choices = marksOf(p, at).map(n => n + 1), text = wordsOf(p, at).trim()
  return choices.length || text ? [{ question: i + 1, ...(choices.length ? { choices } : {}), ...(text ? { text } : {}) }] : []
})
/** Whether what is still open asks to be answered: not once someone has said something about all of it. */
export const invited = (q: Question) => !q.mine || !!q.mine.pass || !!q.waiting
/** Where Return goes from a field: the next question in words with nothing in it, `none` while only choices are open, and nothing once there is something for each. */
export function nextOpen(q: Question, d: AnswerDraft | undefined, from = -1): number | 'none' | undefined {
  const done = eachOf(q, d).map(s => s.question - 1), open = partsOf(q).flatMap((p, i) => done.includes(i) ? [] : [{ i, words: !p.choices?.length }])
  if (!open.length) return undefined
  const fields = open.filter(o => o.words).map(o => o.i)
  return fields.find(i => i > from) ?? fields[0] ?? 'none'
}
/** Opens the fields of all that someone answered. */
export const reopened = (q: Question, d?: AnswerDraft) => (q.mine?.each ?? []).reduce((d, { question: n }) => drafted(d, { ...draftOf(d, n - 1), text: wordsOf(partOf(q, n - 1), draftOf(d, n - 1)) }, n - 1), q.mine?.text ? { ...d, text: wordsOf(q, d) } : d)
/** Whether an answer that was sent is being changed, and not only another one added. */
export const changes = (q: Question, d?: AnswerDraft) => !!q.mine && !!d && (d.text !== undefined || partsOf(q).some((p, i) => isAnswered(p) && d.each?.[i]))
/** Leaving the field of one of several. What was answered stays as it was, and otherwise only an empty one closes. */
export const stopped = (p: Question, d?: AnswerDraft) => isAnswered(p) || !d?.text?.trim() && !marksOf(p, d).length ? undefined : d
/** Words that weren't sent, each under the question they were for. */
export const inThread = (q: Question, d?: AnswerDraft) => [...partsOf(q).map((p, i) => [`**${said(p.title)}**\n`, d?.each?.[i]?.text]), ['', d?.text]].flatMap(([title, text]) => text?.trim() ? [title + text.trim()] : []).join('\n\n')

// MARK: What it says about itself

const nameOf = (a: Author) => isMe(a) ? 'you' : a.name
/** Under the choices: whom it's for until there are answers, and then how many. `names` are in bold. */
export function footOf(q: Question): { before: string; names: string[]; after: string; otherwise?: string } {
  const none = !q.answers?.length, count = q.asked > 1 ? `${q.answered} of ${q.asked} answered` : ''
  const line = (...parts: string[]) => ({ before: parts.filter(Boolean).join(' · '), names: [], after: '' })
  if (q.mine || !q.waiting && !none) return line(q.mine?.pass ? 'You passed' : q.mine && q.questions ? youAnswered(q.mine.each?.length ?? 0, q.questions.length) : '', count)
  const many = q.several ? 'Choose as many as you like' : ''
  if (many && !none && count) return line(many, count)
  const all = [...(q.for ?? [])].sort((a, b) => Number(isMe(b)) - Number(isMe(a))).map(nameOf), names = all.length ? all : q.waiting && q.asked === 1 ? ['you'] : []
  // What happens if nobody answers is no longer a question once someone has.
  const otherwise = none ? q.otherwise : undefined
  return { before: `${many ? many + '. ' : ''}For ${names.length ? '' : 'everyone'}`, names, after: otherwise ? '. ' : '', otherwise }
}
const numbers = ['three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten']
const youAnswered = (n: number, all: number) => 'You answered' + (!n || all < 2 ? '' : n < all ? ` ${n} of ${all}` : all === 2 ? ' both' : ` all ${numbers[all - 3] ?? all}`)
/** Names in a sentence, a few of them and how many more. */
export function namesIn(names: string[], most = 4): { name?: string; between: string }[] {
  const some = names.length > most + 1 ? names.slice(0, most) : names, more = names.length - some.length
  return some.map((name, i) => {
    const last = i === some.length - 1
    return { name, between: more && last ? ` and ${more} others` : last ? '' : !more && i === some.length - 2 ? ' and ' : ', ' }
  })
}
/** Which choices those are in the list. The command counts them from 1. */
export const chosenIn = (a?: { choices?: number[] }) => (a?.choices ?? []).map(n => n - 1)
/** How a closed question ended, before the words that go with it. A choice that is a whole sentence isn't said again: it has the check. */
export function wentWith(q: Question): string {
  const names = chosenIn(q.closed).flatMap(i => q.choices?.[i] ? [said(q.choices[i].text).replace(/[.\s]+$/, '')] : []), all = list(names)
  return !names.length ? q.closed?.text ? '' : 'Closed' : all.length > 80 ? 'Decided.' : `Went with ${all}.`
}
/** On a button. */
export const chooses = (text: string) => { const name = said(text); return name.length > 32 ? 'Choose This' : `Choose ${name}` }

// MARK: Answering

/** All of what someone answers. With nothing in it, it takes back what they said. */
export interface Given { choices: number[]; text: string; each?: Said[] }
const isNothing = (g: Given) => !g.choices.length && !g.text.trim() && !g.each?.length
const same = (a: number[], b: number[]) => a.length === b.length && a.every(i => b.includes(i))
/** The marks as they are now, sent or not. */
export const marksOf = (q: Question, d?: AnswerDraft) => d?.choices ?? (d?.closes ? [] : chosenIn(q.mine))

/** A press on a choice marks it or takes its mark away. Nothing goes before the button is pressed. */
export function press(q: Question, d: AnswerDraft | undefined, i: number): AnswerDraft {
  const marks = marksOf(q, d), choices = marks.includes(i) ? marks.filter(o => o !== i) : q.several ? [...marks, i].sort((a, b) => a - b) : [i]
  return { ...d, choices: !d?.closes && same(choices, chosenIn(q.mine)) ? undefined : choices }
}
/** The words in the field: what is written, or else what was said before. */
export const wordsOf = (q: Question, d?: AnswerDraft) => d?.text ?? (d?.closes ? '' : q.mine?.text ?? '')
/** Leaving the field. What is marked for a first answer stays, with its note. On a card with several, so does what is written for one. */
export const left = (q: Question, d?: AnswerDraft): AnswerDraft | undefined => q.questions ? d?.closes ? undefined : partsOf(q).reduce<AnswerDraft | undefined>((now, p, i) => drafted(now, stopped(p, draftOf(d, i)), i), undefined) : d && !d.closes && !q.mine && marksOf(q, d).length ? d : undefined
/** What stays on a question that was closed while someone was writing. */
export const unsaid = (q: Question, d?: AnswerDraft): AnswerDraft | undefined => {
  const text = d?.text?.trim()
  const own = text && text !== q.mine?.text && !(d?.closes && text === q.closed?.text) ? { text: d!.text } : undefined
  return partsOf(q).reduce((now, p, i) => drafted(now, unsaid(p, draftOf(d, i)), i), own as AnswerDraft | undefined)
}
/** What a press of the button sends, or nothing while there is nothing new to send. */
export function toSend(q: Question, d?: AnswerDraft): Given | undefined {
  const choices = marksOf(q, d), text = wordsOf(q, d).trim()
  if (q.questions) {
    const each = eachOf(q, d), given = { choices, text, each }
    return d && (d.closes ? !isNothing(given) : text !== (q.mine?.text ?? '') || partsOf(q).some((p, i) => toSend(p, draftOf(d, i)))) ? given : undefined
  }
  if (d?.closes) return choices.length || text ? { choices, text } : undefined
  return d && (!same(choices, chosenIn(q.mine)) || text !== (q.mine?.text ?? '')) ? { choices, text } : undefined
}
/** What the button does with that. While some of several are open, it still answers. */
export function doesWith(q: Question, g?: Given): string {
  if (!q.mine || q.mine.pass) return 'Answer'
  if (g && isNothing(g)) return 'Take Back'
  return q.questions && (q.mine.each?.length ?? 0) < q.questions.length ? 'Answer' : 'Save'
}
export function commandFor(m: Message, g: Given, closes = false): string[] {
  return [closes ? 'close' : 'answer', m.chat, m.id, '--local', ...(isNothing(g) ? ['--take-back'] : g.each ? ['--from-json'] : g.choices.flatMap(i => ['--choice', String(i + 1)])), ...(g.text.trim() && !g.each ? ['-'] : [])]
}
/** What that command reads. */
export const inputFor = (g: Given) => g.each ? JSON.stringify({ each: g.each, text: g.text }) : g.text

// MARK: Notifications

const lineOf = (m: Message) => m.from ? m.question ? `${m.from.name} asks: ${says(m)}` : `${m.from.name}: ${says(m)}` : says(m)
/** The last message a notification shows where it leads. Words written there answer it if it is a question that waits for you. */
export const seenIn = (w: Wake) => w.messages.findLast(m => w.thread ? m.thread === w.thread || m.id === w.thread : m.in_chat !== false)?.id
/** A question on its own is named after who asks. */
export function noticeOf(w: Wake): { title: string; text: string } {
  const place = w.group_title ? `${w.title} · ${w.group_title}` : w.title, one = w.messages.length === 1 ? w.messages[0]! : undefined
  if (one?.question && one.from) return { title: w.title === one.from.name ? `${one.from.name} asks` : `${one.from.name} asks in ${place}`, text: says(one) }
  const more = w.messages.length - 3
  return { title: place, text: [...(more > 0 ? [`${more} earlier`] : []), ...w.messages.slice(-3).map(lineOf)].join('\n') }
}
