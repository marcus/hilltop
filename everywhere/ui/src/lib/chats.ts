import { idOf } from './icons.ts'
import { gist, said } from './markdown.ts'
import type { Author, Chat, Member, Message, Open } from './types'

// How a chat and its members read. The apps say the same in Chat.swift.

export const isMe = (m: { mine?: boolean; agent?: string }) => m.mine === true && !m.agent
export const isActive = (c: { state: string }) => c.state === 'active'
/** Whether agents wait for their name is a choice once there are some. */
export const hasAgents = (c: Chat) => isActive(c) && c.members.some(m => m.kind === 'agent')
/** Beside Send where they answer by themselves, to have them wait. */
export const canHushAgents = (c: Chat) => hasAgents(c) && c.agents_paused !== true
/** What the server doesn't have yet can't be answered. */
export const canReact = (c: Chat, m: Message) => isActive(c) && isTalk(m) && m.pos !== undefined && !m.deleted
/** Your own words, once they have been sent. Files stay as they are, and so does a card, because answers refer to it or its words are only a part of it. */
export const canEdit = (c: Chat, m: Message) => isActive(c) && isTalk(m) && !!m.from && isMe(m.from) && !!m.text && !m.question && !m.announcement && !m.invitation && !m.local && !m.failed && !m.deleted
/** Your own message, once sent. One that never went is taken back from here alone. */
export const canDelete = (c: Chat, m: Message) => isActive(c) && isTalk(m) && !!m.from && isMe(m.from) && m.pos !== undefined && !m.deleted && !m.local
/** What stays of a deleted message when it has replies. */
export const withoutWords = (m: Message): Message => ({
  ...m, deleted: true, text: '', edited: undefined, files: undefined, summary: undefined,
  question: undefined, announcement: undefined, invitation: undefined, mentions: undefined, everyone: undefined, reactions: undefined, reactions_pending: undefined,
})
/** Taken back, and nothing was said to it. */
export const isGone = (m: Message) => m.deleted === true && !(m.replies?.count)
export const names = (m: Message, id: string) => m.mentions?.some(a => idOf(a) === id) === true
export const isUnread = (c: Chat) => isActive(c) && (c.unread > 0 || c.marked_unread === true)
export const others = (c: Chat) => c.members.filter(m => !isMe(m))
export const me = (c: Chat) => c.members.find(isMe)
export const facesOf = (c: Chat) => { const o = others(c); return o.length ? o : c.members }
export const isTalk = (m: Message) => m.kind === 'message'
/** Whether anything has been said in this chat, even before its messages are loaded. */
export const hasTalked = (c?: Chat, loaded?: Message[]) => !!c?.last || !!loaded?.some(isTalk)
/** The thread a reply is only in. Nothing for what the chat shows, which the command says. */
export const onlyIn = (m: Pick<Message, 'thread' | 'in_chat'>) => m.in_chat === false ? m.thread : undefined
/** The thread it is in. A message nobody has answered is the start of its own. */
export const threadOf = (m: Message) => m.thread || m.id
/** Where something is said: a chat, or one thread in it. */
export const placeOf = (chat: string, thread?: string) => thread ? chat + '/' + thread : chat
/** Where unsaved words for an edited message are kept. */
export const editKey = (chat: string, message: string) => chat + '/' + message
/** Where files from other programs wait, until you say which chat they are for. */
export const sharePlace = 'share'
export function parts(place: string): [chat: string, thread?: string] { const [chat, thread] = place.split('/'); return [chat!, thread] }
/** Messages as fetched, with the earlier ones already here as long as the two meet, and what is still on its way. */
export function joined(place: string, now: Message[], fresh: Message[], page: number): { all: Message[]; more?: boolean } {
  // A thread's first message leads, however many replies there are between it and the newest.
  const lead = parts(place)[1] ? fresh.slice(0, 1) : [], rest = fresh.slice(lead.length), have = new Set(fresh.map(m => m.id))
  const first = Math.min(...rest.map(m => m.pos ?? Infinity)), old = now.filter(m => m.id !== lead[0]?.id)
  // They meet where the page begins. Something of yours can be further on already, with a gap before it.
  const earlier = fresh.length >= page && old.some(m => m.id === rest[0]?.id) ? old.filter(m => (m.pos ?? Infinity) < first) : []
  return { all: [...lead, ...earlier, ...rest, ...old.filter(m => m.local && !have.has(m.id))], more: earlier.length ? undefined : fresh.length >= page }
}
/** A part of a conversation far back, with the same messages as they are now. One still on its way has no place yet, so it doesn't say how far they reach. */
export function renewed(place: string, now: Message[], fresh: Message[]): Message[] {
  const lead = now.slice(0, parts(place)[1] ? 1 : 0), have = new Set([...lead, ...fresh].map(m => m.id)), end = fresh.findLast(m => m.pos !== undefined)?.pos ?? 0
  return [...lead, ...fresh.filter(m => m.id !== lead[0]?.id), ...now.slice(lead.length).filter(m => (m.pos ?? Infinity) > end && !have.has(m.id))]
}
export const countOf = (n: number) => n === 1 ? '1 reply' : `${n} replies`
export function newsOf(first: Message): string {
  const from = (first.replies?.from ?? []).filter(a => !isMe(a)), new_ = first.replies?.unread ?? 1
  if (new_ > 1) return `${new_} new replies to ${first.from ? isMe(first.from) ? 'you' : first.from.name : 'a message'}`
  const one = from[0], said = `${one?.name ?? 'Someone'} replied`
  // Someone going on in a thread of their own. Its first words come next.
  return one && first.from && one.seat === first.from.seat && one.agent === first.from.agent ? said : `${said} to ${first.from ? isMe(first.from) ? 'you' : first.from.name : 'a message'}`
}
/** What someone is asked into. */
export const askedInto = (m: Message) => m.invitation?.title || 'a chat'
export const says = (m: Message) => m.invitation ? `Join ${askedInto(m)}` : (m.question || m.announcement ? said((m.question ?? m.announcement)!.title) : gist(m.text)) || m.summary || ''

/** Each stays on one line. */
export const notListening = 'Not\u00a0listening', notHere = 'Not\u00a0here\u00a0yet'
/** Why an agent may not answer: its computer hasn't been on since it was added, or nothing there listens for it. */
export const absence = (m: Member): string | undefined => m.kind !== 'agent' ? undefined : m.waiting ? notHere : m.listening === false ? notListening : undefined
export function ownership(m: Member): string {
  if (m.kind !== 'agent') return ''
  return m.mine ? 'your agent' : m.owner ? `${m.owner}’s agent` : 'agent'
}
/** Beside an agent's name where you pick or mention one: whose it is, and whether it can answer. */
export const whose = (m: Member) => [ownership(m), absence(m)].filter(Boolean).join(' · ')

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

/** A few complete groups, even if the next person has several agents. */
export function compactRoster(groups: Member[][], limit: number): Member[][] {
  let left = limit
  for (const [i, group] of groups.entries()) {
    if (group.length > left) return i ? groups.slice(0, i) : [group.slice(0, limit)]
    left -= group.length
  }
  return groups
}

/** The line under a name in Chat Info. An agent under its person doesn't repeat whose it is. */
export function about(m: Member, nested = false): string {
  const own = ownership(m), said = m.kind === 'person' ? [isMe(m) ? 'You' : '', m.invited_by ? `Invited by ${m.invited_by}` : ''] : [nested ? 'Agent' : own.charAt(0).toUpperCase() + own.slice(1), m.device_name, absence(m)]
  return said.filter(s => s).join(' · ')
}
/** What removing someone does, naming everyone who shares their place. Nothing where you can't. */
export function removal(c: Chat, m: Member): string | undefined {
  if (!isActive(c)) return
  if (m.mine && m.agent) return `Remove ${m.name}`
  return m.can_remove ? `Remove ${list(c.members.filter(o => o.seat === m.seat).map(o => o.name))}` : undefined
}
export const audience = (l: Open) => l.history === 'seat' ? 'For another device' : l.for_person ? `For ${l.for_person.name}` : l.for_username ? `For @${l.for_username}` : l.for_agent ? 'For an agent' : 'For a friend'
export function terms(l: Open, now: number): string {
  const from = `From ${l.mine ? 'you' : l.made_by ?? 'someone'}`
  return l.expires ? `${from}, until ${l.history === 'seat' ? until(l.expires, now) : formats.date.format(l.expires)}` : from
}

/** Nothing is there to send. The name alone isn't, as long as it is the one that was put there. */
export const isBlankDraft = (draft: string | undefined, named: string | undefined) => {
  const words = (draft ?? '').trim()
  return !words || words === named
}
/** An auto-inserted @name that hasn't been added to yet. */
export const isUntouchedName = (draft: string | undefined, named: string | undefined) => !!named && draft === named + ' '
/** What someone types. The name goes whole when they begin to delete it, and stays out once changed. */
export function nextDraft(was: string | undefined, named: string | undefined, typed: string): { draft: string; named?: string } {
  const draft = !typed || isUntouchedName(was, named) && typed === named ? '' : typed
  return { draft, named: named && !draft.startsWith(named) ? '' : named }
}

/** Unsaved words for each message you start editing, so switching to another message keeps what you typed. */
export function startEdit(editing: Record<string, string>, drafts: Record<string, string>, place: string, m: Pick<Message, 'chat' | 'id' | 'text'>) {
  const key = editKey(m.chat, m.id)
  editing[place] = m.id
  if (drafts[key] === undefined) drafts[key] = m.text
}
export function discardEdit(editing: Record<string, string>, drafts: Record<string, string>, place: string) {
  const id = editing[place]
  if (!id) return false
  delete editing[place]
  delete drafts[editKey(parts(place)[0], id)]
  return true
}

/** An untouched auto-inserted @name makes way for whoever you are answering now. */
export function replaceUntouchedName(drafts: Record<string, string>, named: Record<string, string>, place: string, agentName?: string): boolean {
  if (isUntouchedName(drafts[place], named[place])) { delete drafts[place]; delete named[place] }
  if (!agentName || named[place] !== undefined || drafts[place] !== undefined) return false
  named[place] = '@' + agentName
  drafts[place] = '@' + agentName + ' '
  return true
}

/** Who spoke last in a thread, other than you. Until the replies are here, the first message knows who wrote them. */
export function lastToSpeak(said?: Message[]): Author | undefined {
  const first = said?.[0]
  if (!said || !first) return undefined
  return said.slice(1).findLast(m => isTalk(m) && m.from && !isMe(m.from))?.from
    ?? first.replies?.from.find(a => !isMe(a))
    ?? (first.from && isMe(first.from) ? undefined : first.from)
}

/** The command offers the words. The arrival must still be last, even among local messages. */
export function greeting(c: Chat, last: Message | undefined, greeted?: string) {
  const hello = c.hello
  if (!hello || !isActive(c) || last?.chat !== c.id || last.id !== hello.event || greeted === hello.event) return
  const member = c.members.find(m => idOf(m) === idOf(hello))
  if (member) return { ...hello, member }
}

/** Your newest message that an agent it names has shown no sign of seeing, a minute on. */
export interface Overlooked { message: string; words: string; help?: string }
export const patience = 60_000

// An edit wakes nobody, so an edited message never says an agent hasn't seen it.
const isWaiting = (m: Message) => isTalk(m) && !m.edited && m.pos !== undefined && !!m.from && isMe(m.from) && m.mentions?.some(a => !!a.agent) === true

function hasSeen(talk: Message[], agent: Member, m: Message, after: Message[], now: number, threadOfChat?: (thread: string) => Message[] | undefined): boolean {
  const id = idOf(agent)
  if (m.seen_by_refs ? m.seen_by_refs.some(r => idOf(r) === id) : m.seen_by?.includes(agent.label)) return true
  if (after.some(o => o.from && idOf(o.from) === id)) return true
  if (m.replies?.from.some(a => idOf(a) === id)) return true
  // A reply that was also sent to the chat belongs to its thread; the agent may have answered there.
  if (m.thread && m.thread !== m.id) {
    const root = talk.find(o => o.id === m.thread)
    if (root?.replies && root.replies.last_at >= m.at) {
      const from = root.replies.from, ai = from.findIndex(a => idOf(a) === id), mi = from.findIndex(isMe)
      if (ai >= 0 && (mi < 0 || ai < mi)) return true
    }
    if (threadOfChat?.(m.thread)?.some(o => o.from && idOf(o.from) === id && (o.pos !== undefined && m.pos !== undefined ? o.pos > m.pos : o.at > m.at))) return true
  }
  if (m.reactions?.some(r => r.by.some(a => idOf(a) === id))) return true
  return agent.replying?.some(r => !r.pending && r.until > now && (r.thread ? r.thread === threadOf(m) : m.in_chat !== false)) === true
}

export function overlooked(c: Chat, talk: Message[], now: number, offline = false, threadOfChat?: (thread: string) => Message[] | undefined): Overlooked | undefined {
  // Without a connection, nobody here can tell.
  if (!isActive(c) || offline || c.offline) return undefined
  for (let i = talk.length - 1; i >= 0; i--) {
    const m = talk[i]!
    if (!isWaiting(m) || now - m.at < patience) continue
    const left = c.members.filter(a => a.kind === 'agent' && names(m, idOf(a)) && !hasSeen(talk, a, m, talk.slice(i + 1), now, threadOfChat))
    if (!left.length) continue
    const words = `${list(left.map(a => a.name))} ${left.length === 1 ? 'hasn’t' : 'haven’t'} seen this yet`
    const yours = left.filter(a => a.your_agent).map(a => a.name)
    const help = yours.length ? `In the app where you run ${list(yours)}, ask ${yours.length === 1 ? 'it' : 'each agent'} to catch up and start listening for Hilltop mentions again.` : undefined
    return { message: m.id, words, help }
  }
  return undefined
}

/** When to look again. No event comes then. */
export function looksAgain(c: Chat, talk: Message[], now: number): number | undefined {
  if (!isActive(c)) return undefined
  let next = Infinity
  for (const m of talk) if (isWaiting(m) && m.at + patience > now) next = Math.min(next, m.at + patience)
  return next < Infinity ? next : undefined
}

export function list(names: string[]): string { return new Intl.ListFormat('en', { type: 'conjunction' }).format(names) }

const day = (t: number) => { const d = new Date(t); return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime() }
const daysSince = (t: number, now: number) => Math.round((day(now) - day(t)) / 86_400_000)
const formats = {
  clock: new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' }),
  weekday: new Intl.DateTimeFormat(undefined, { weekday: 'long' }),
  date: new Intl.DateTimeFormat(undefined, { month: 'short', day: 'numeric' }),
  then: new Intl.DateTimeFormat(undefined, { weekday: 'long', hour: 'numeric', minute: '2-digit' }),
  day: new Intl.DateTimeFormat(undefined, { weekday: 'long', month: 'long', day: 'numeric' }),
}
export const clock = (t: number) => formats.clock.format(t)
/** A time to come, with its day unless that is today. */
export const until = (t: number, now: number) => sameDay(t, now) ? clock(t) : formats.then.format(t)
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
