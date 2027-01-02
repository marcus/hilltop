import { canDelete, canEdit, canReact, isActive, placeOf } from './chats'
import { copyMessage, selectedIn } from './clipboard'
import { quick } from './emoji'
import { files } from './files.svelte'
import { copy } from './hilltop'
import { shown } from './links'
import { codesIn, linksIn } from './markdown'
import { canAnswer } from './questions'
import { questions } from './questions.svelte'
import { reactions } from './reactions.svelte'
import { phone } from './phone'
import { store, type Item } from './store.svelte'
import type { Chat, Message } from './types'

/** What a menu was asked for. `on` is what the pointer or the keyboard was on. */
export interface Asked { chat: Chat; message: Message; thread?: string; on: Element }

/** Everything there is to do with a message, in the Mac's order. Each line is one kind, and gives nothing where there is none. A file or picture in it has choices of its own. */
export function choices(a: Asked): Item[] {
  const own = file(a)
  return own.length ? own : [
    ...react(a),
    ...answer(a),
    ...edit(a),
    ...asked(a),
    ...words(a),
    ...codes(a),
    // Holding words brings this menu on a phone, so they are selected on a page of their own.
    ...(phone && a.message.text ? [{ name: 'Select Text', go: () => { store.selecting = a.message } }] : []),
    ...links(a),
    ...del(a),
  ]
}

function file({ chat, message, thread, on }: Asked): Item[] {
  const id = on.closest<HTMLElement>('[data-file]')?.dataset.file, it = message.files?.find(f => f.id === id), tile = on.closest<HTMLElement>('[data-opens]')
  if (!it) return []
  const actions = files.choices(it, message, tile ? () => tile.click() : undefined)
  if (!reactions.canMake(it, message)) return actions
  actions.splice(1, 0, { name: 'Make Reaction', go: () => { reactions.making = { file: it, message } } })
  return [...react({ chat, message, thread, on }), ...actions]
}

const react = ({ chat, message: m, thread }: Asked): Item[] => canReact(chat, m) ? [{ name: 'React', items: [
  ...quick.map(e => ({ name: e, go: () => reactions.react(e, m, thread) })),
  { name: 'More Emoji…', line: true, go: () => reactions.ask(m, thread, true) },
] }, ...(phone && chat.art?.length ? [{ name: 'Group Reactions', go: () => reactions.ask(m, thread, true) }] : [])] : []
/** Opens the thread of a message. What the server doesn't have yet can't be answered, and in a thread you're there already. */
export const answerTo = (chat: Chat, m: Message, thread?: string) => !thread && isActive(chat) && m.pos !== undefined && !m.deleted ? () => store.replyTo(m) : undefined
const answer = ({ chat, message, thread }: Asked): Item[] => { const go = answerTo(chat, message, thread); return go ? [{ name: 'Reply in Thread', go }] : [] }
const edit = ({ chat, message, thread }: Asked): Item[] => canEdit(chat, message) && store.editing[placeOf(chat.id, thread)] !== message.id ? [{ name: 'Edit', go: () => store.edit(message, thread) }] : []
/** What there is to do with a question besides answering it on its card. */
const asked = ({ chat, message: m, thread }: Asked): Item[] => !canAnswer(chat, m) ? [] : [
  // With some of several answered there is nothing to pass on, and it would take those back.
  ...(m.question!.waiting && !m.question!.mine ? [{ name: 'Pass', go: () => questions.pass(m, thread) }] : []),
  ...(m.question!.can_close ? [{ name: m.question!.questions ? 'Close Questions' : 'Close Question', go: () => questions.beginClosing(m) }] : []),
]
const del = ({ chat, message }: Asked): Item[] => canDelete(chat, message) ? [{ name: 'Delete', alert: true, line: true, go: () => { store.deleting = message } }] : []
/** The words that are selected in it, or else all of them. */
function words({ message: m, on }: Asked): Item[] {
  const row = on.closest('article'), some = row && selectedIn(row)
  return some || m.text ? [{ name: 'Copy', go: () => void (some ? some() : copyMessage(m.text)) }] : []
}
const codes = ({ message }: Asked): Item[] => codesIn(message.text).slice(0, 9).map((code, i, all) => ({ name: all.length === 1 ? 'Copy Code' : `Copy Code ${i + 1}`, go: () => void copy(code) }))
/** Where each one goes, in full. */
function links({ message }: Asked): Item[] {
  const all = linksIn(message.text).slice(0, 20).map(shown), take = (l: string) => () => void copy(l)
  return all.length > 1 ? [{ name: 'Copy Link', items: all.map(l => ({ name: l, go: take(l) })) }] : all.map(l => ({ name: 'Copy Link', go: take(l) }))
}

/** Opens it. */
// On a phone it says who chose what you hold, as pointing at the icons does elsewhere.
export function showChoices(a: Asked, x: number, y: number) { const items = choices(a); if (items.length) store.menu = { x, y, items, name: a.on.closest<HTMLElement>('.choice')?.dataset.chose } }
