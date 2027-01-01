import { brief, isMe } from './chats.ts'
import { isPicture } from './files.ts'
import { nameOf, opens, shown } from './links.ts'
import { blocks, said, words } from './markdown.ts'
import type { Destination } from './found'
import type { Attachment, Message } from './types'

export const sharedKinds = ['pictures', 'files', 'links'] as const
export type SharedKind = typeof sharedKinds[number]
export type SharedPage = SharedKind | 'decisions'

/** The position and ID lead to the question. Only paging uses where it closed. */
export interface Decision extends Destination { pos: number; in_chat: boolean; closed_pos: number; at: number; title: string; text: string }
export function decisionsIn(rows: Decision[], limit: number) {
  const items = rows.map(d => ({ ...d, title: said(d.title), text: said(d.text) }))
  return { items, read: rows.length, before: rows.length < limit ? undefined : rows.at(-1)?.closed_pos }
}

export const nameOfKind = (k: SharedKind) => k[0]!.toUpperCase() + k.slice(1)
/** “Pictures, Files and Links”, or those there are. */
export function titleOfShared(kinds: SharedKind[]): string { const n = kinds.map(nameOfKind); return n.length > 1 ? n.slice(0, -1).join(', ') + ' and ' + n.at(-1) : n[0] ?? '' }

/** One picture, file or link, and the message to go to. */
export interface SharedItem { id: string; message: Message; file?: Attachment; link?: { words: string; address: string } }

/** Each place once, in the order they come. An address in code is code. */
export function linksIn(text: string): { words: string; address: string }[] {
  if (!/:\/\/|www\./.test(text)) return []
  const lines = blocks(text).flatMap(b => b.kind === 'code' ? [] : b.kind === 'list' ? b.items.map(i => i.text) : b.kind === 'table' ? [b.header, ...b.rows].flat() : [b.text])
  const out: { words: string; address: string }[] = []
  let last: { words: string; address: string } | undefined
  for (const s of lines.flatMap(l => [...words(l), { text: '', link: undefined }])) {
    // Bold words in the middle of a link are still the one link.
    if (s.link && last?.address === s.link) { last.words += s.text; continue }
    last = undefined
    // A mail address is someone, not something shared.
    if (!s.link || !opens(s.link) || /^mailto:/i.test(s.link) || out.some(o => o.address === s.link)) continue
    out.push(last = { words: s.text, address: s.link })
  }
  return out
}
export function sharedIn(kind: SharedKind, messages: Message[]): SharedItem[] {
  return messages.flatMap<SharedItem>(m => kind === 'links' ? linksIn(m.text).map(link => ({ id: m.id + '/' + link.address, message: m, link }))
    : (m.files ?? []).filter(f => isPicture(f) === (kind === 'pictures')).map(file => ({ id: m.id + '/' + file.id, message: m, file })))
}
export const nameOfShared = (i: SharedItem) => i.file?.name ?? i.link!.words
/** Where someone's own words for a link lead, then who and when. */
export function detailOf(i: SharedItem, now: number): string {
  const l = i.link, place = l && l.words !== shown(l.address) && l.words !== l.address && l.words !== nameOf(l.address) ? new URL(l.address).hostname : undefined
  return [place, i.message.from && (isMe(i.message.from) ? 'You' : i.message.from.name), brief(i.message.at, now)].filter(Boolean).join(', ')
}
