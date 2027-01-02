import { isBlankDraft, isMe, parts } from './chats.ts'
import { canWrite } from './groups.ts'
import { blocks } from './markdown.ts'
import type { Author, Chat, Message } from './types.ts'

/** Only existing composers on this device. A picture can be the entire draft. */
export function draftPlaces(drafts: Record<string, string>, named: Record<string, string>, waiting: Record<string, unknown[]>, chat: (id: string) => Chat | undefined) {
  return [...new Set([...Object.keys(drafts), ...Object.keys(waiting)])].sort().flatMap(place => {
    const [id, thread] = parts(place), c = chat(id)
    if (!c || !canWrite(c) || (!waiting[place]?.length && isBlankDraft(drafts[place], named[place]))) return []
    return [{ place, chat: c, thread }]
  })
}

/** What a search found in the messages on this computer, newest first. `more` says there are older ones. */
export interface Found { messages: FoundMessage[]; more: boolean }
export interface FoundMessage extends Destination {
  title: string; group_title?: string; at: number; from: Author
  /** One line around the first match. */
  words: { text: string; match?: boolean }[]
  /** The names of the files that match. */
  files?: string[]
}
/** A message that can be gone to. */
export type Destination = Pick<Message, 'id' | 'chat' | 'pos' | 'thread' | 'in_chat'>

/** Without capitals and accents, and where each letter was. */
function plain(text: string) {
  let out = '', i = 0
  const from: number[] = []
  for (const c of text) {
    const p = c.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase()
    for (let n = 0; n < p.length; n++) from.push(i)
    out += p; i += c.length
  }
  return { out, from: [...from, i] }
}
/** Where these words are. `begins` is only where they begin a word. */
export function placeIn(text: string, words: string, begins = false): [from: number, to: number] | undefined {
  const all = plain(text), sought = plain(words).out
  if (!sought) return
  for (let at = all.out.indexOf(sought); at >= 0; at = all.out.indexOf(sought, at + 1))
    if (!begins || !/[\p{L}\p{N}]$/u.test(all.out.slice(Math.max(0, at - 2), at))) return [all.from[at]!, all.from[at + sought.length]!]
}

/** Nothing when a chat doesn't match. Otherwise who does, or nobody when it is the title or group title. */
export function matching(c: Chat, query: string, groupTitle = c.group_title): string[] | undefined {
  if (placeIn(c.title, query)) return []
  if (groupTitle && placeIn(groupTitle, query)) return []
  const who = c.members.filter(m => placeIn(m.name, query))
  return who.length ? who.map(m => isMe(m) ? 'You' : m.name) : undefined
}

/** What has to be opened before these words show: the rest of a long message, or long code in it. */
export const folding = (m: Message, words: string) => {
  const card = m.question ?? m.announcement, all = [{ id: m.id, text: card ? card.body : m.text }, ...(m.question?.questions ?? []).map((q, n) => ({ id: partKey(m, n), text: q.body }))]
  return all.flatMap(({ id, text }) => [id, ...blocks(text ?? '').flatMap((b, i) => {
    const text = b.kind === 'code' ? b.code : b.kind === 'table' ? [b.header, ...b.rows].map(r => r.join('  ')).join('\n') : ''
    return placeIn(text, words) ? [`${id}/${i}`] : []
  })])
}
/** What was opened in one of several questions is kept under this. */
export const partKey = (m: Message, part?: number) => part === undefined ? m.id : `${m.id}/part/${part}`
