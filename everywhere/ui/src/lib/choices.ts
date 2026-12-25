import { canReact, isActive, threadOf } from './chats'
import { copyMessage, selectedIn } from './clipboard'
import { quick } from './emoji'
import { copy } from './hilltop'
import { shown } from './links'
import { codesIn, linksIn } from './markdown'
import { reactions } from './reactions.svelte'
import { store, type Item } from './store.svelte'
import type { Chat, Message } from './types'

/** What a menu was asked for. `on` is what the pointer was on, and nothing for the keyboard. */
export interface Asked { chat: Chat; message: Message; thread?: string; on?: Element }

/** Everything there is to do with a message, in the Mac's order. Each line is one kind, and gives nothing where there is none. */
export const choices = (a: Asked): Item[] => [
  ...react(a),
  ...answer(a),
  ...words(a),
  ...codes(a),
  ...links(a),
]

const react = ({ chat, message: m, thread }: Asked): Item[] => canReact(chat, m) ? [{ name: 'React', items: [
  ...quick.map(e => ({ name: e, go: () => reactions.react(e, m, thread) })),
  { name: 'More Emoji…', line: true, go: () => reactions.ask(m, thread, true) },
] }] : []
/** Opens the thread of a message. What the server doesn't have yet can't be answered, and in a thread you're there already. */
export const answerTo = (chat: Chat, m: Message, thread?: string) => !thread && isActive(chat) && m.pos !== undefined ? () => store.openThread(threadOf(m)) : undefined
const answer = ({ chat, message, thread }: Asked): Item[] => { const go = answerTo(chat, message, thread); return go ? [{ name: 'Reply in Thread', go }] : [] }
/** The words that are selected in it, or else all of them. */
function words({ message: m, on }: Asked): Item[] {
  const row = on?.closest('article'), some = row && selectedIn(row)
  return some || m.text ? [{ name: 'Copy', go: () => void (some ? some() : copyMessage(m.text)) }] : []
}
const codes = ({ message }: Asked): Item[] => codesIn(message.text).slice(0, 9).map((code, i, all) => ({ name: all.length === 1 ? 'Copy Code' : `Copy Code ${i + 1}`, go: () => void copy(code) }))
/** Where each one goes, in full. */
function links({ message }: Asked): Item[] {
  const all = linksIn(message.text).slice(0, 20).map(shown), take = (l: string) => () => void copy(l)
  return all.length > 1 ? [{ name: 'Copy Link', items: all.map(l => ({ name: l, go: take(l) })) }] : all.map(l => ({ name: 'Copy Link', go: take(l) }))
}

/** Opens it. From the keyboard it's under the name, where the message begins. */
export function showChoices(a: Asked, x: number, y: number) { const items = choices(a); if (items.length) store.menu = { x, y, items } }
