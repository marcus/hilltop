import { gist } from './markdown.ts'
import type { Chat, Member, Message } from './types'

// How a chat and its members read. The apps say the same in Chat.swift.

export const isMe = (m: { mine?: boolean; agent?: string }) => m.mine === true && !m.agent
export const isActive = (c: Chat) => c.state === 'active'
export const isUnread = (c: Chat) => isActive(c) && (c.unread > 0 || c.marked_unread === true)
export const others = (c: Chat) => c.members.filter(m => !isMe(m))
export const me = (c: Chat) => c.members.find(isMe)
export const facesOf = (c: Chat) => { const o = others(c); return o.length ? o : c.members }
export const isTalk = (m: Message) => m.kind === 'message'
export const showsInChat = (m: Message) => !isTalk(m) || !m.thread || m.thread === m.id || m.in_chat === true
export const says = (m: Message) => gist(m.text) || m.summary || ''

export function ownership(m: Member): string {
  if (m.kind !== 'agent') return ''
  return m.mine ? 'your agent' : m.owner ? `${m.owner}’s agent` : 'agent'
}

export function preview(c: Chat): string {
  if (!isActive(c)) return c.note ?? ''
  const rest = others(c)
  if (!c.last) return rest.length ? 'No messages yet' : 'Just you so far'
  const line = says(c.last), from = c.last.from
  if (!from) return line
  return isMe(from) ? `You: ${line}` : rest.length > 1 ? `${from.name}: ${line}` : line
}

/** Pinned first, then the latest. */
export function sorted(list: Chat[]): Chat[] {
  const by = (a: [number, string], b: [number, string]) => a[0] - b[0] || (a[1] < b[1] ? -1 : 1)
  return [
    ...list.filter(c => c.pinned_at).sort((a, b) => by([a.pinned_at!, a.id], [b.pinned_at!, b.id])),
    ...list.filter(c => !c.pinned_at).sort((a, b) => by([b.last_at ?? 0, b.id], [a.last_at ?? 0, a.id])),
  ]
}

/** You first, then each person with their agents, then agents whose person isn't here. */
export function grouped(c: Chat): Member[][] {
  const roster = [...c.members.filter(isMe), ...others(c)], people = roster.filter(m => m.kind === 'person')
  const groups = people.map(p => [p]), alone: Member[][] = []
  for (const a of roster.filter(m => m.kind === 'agent')) {
    const named = people.filter(p => p.name === a.owner)
    const at = people.findIndex(p => p.seat === a.seat), i = at >= 0 ? at : named.length === 1 ? people.indexOf(named[0]!) : -1
    if (i >= 0) groups[i]!.push(a); else alone.push([a])
  }
  return [...groups, ...alone]
}

export function list(names: string[]): string { return new Intl.ListFormat('en', { type: 'conjunction' }).format(names) }

const day = (t: number) => { const d = new Date(t); return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime() }
const daysSince = (t: number, now: number) => Math.round((day(now) - day(t)) / 86_400_000)
const formats = {
  clock: new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' }),
  weekday: new Intl.DateTimeFormat(undefined, { weekday: 'long' }),
  date: new Intl.DateTimeFormat(undefined, { month: 'short', day: 'numeric' }),
  day: new Intl.DateTimeFormat(undefined, { weekday: 'long', month: 'long', day: 'numeric' }),
}
export const clock = (t: number) => formats.clock.format(t)
export function brief(t: number, now: number): string {
  const n = daysSince(t, now)
  return n <= 0 ? clock(t) : n === 1 ? 'Yesterday' : n <= 6 ? formats.weekday.format(t) : formats.date.format(t)
}
export function dayName(t: number, now: number): string {
  const n = daysSince(t, now)
  return n <= 0 ? 'Today' : n === 1 ? 'Yesterday' : formats.day.format(t)
}
export const sameDay = (a: number, b: number) => day(a) === day(b)

/** An invitation in what was pasted, which may have words around it. */
export const linkIn = (text: string) => text.replace(/\/join(\/?)%23/g, '/join$1#').match(/https?:\/\/[^\s<>"#?]*\/join\/?#[A-Za-z0-9_-]+/)?.[0]
/** Every link ends in 32 random bytes, which is 43 characters. Fewer means it is still being typed. */
export const isWhole = (text: string) => (linkIn(text)?.split('#')[1]?.length ?? 0) >= 43
