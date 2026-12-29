import { isActive, isMe, isUnread, list, notListening, others, whose } from './chats.ts'
import { idOf } from './icons.ts'
import type { Chat, ChatGroup, Member, MyAgent, NewChatDraft, OpenChat } from './types'

// How groups and their chats read, matching Groups.swift and ChatStore+Groups.swift.

export const isOpenChat = (c: Chat) => c.state === 'open'
export const canWrite = (c: Chat) => isActive(c) || isOpenChat(c)
export const isGeneral = (c: Chat, g?: ChatGroup) => !!g && isActive(g) && g.general === c.id
export const isListed = (c: Chat, g?: ChatGroup) => c.listed === true || isGeneral(c, g)
export const isUnlisted = (c: Chat, g?: ChatGroup) => !!c.group && !isListed(c, g) && c.direct !== true
export const canAddChat = (c: Chat) => isActive(c) && !c.group && !c.only_chat && others(c).length > 0
export const canStartIn = (g: ChatGroup) => isActive(g) && !g.only_chat

/** A group is kept the way a chat is, with everyone in it. This is that chat, for all that shows people. */
export const groupRoom = (g: ChatGroup): Chat => ({
  id: g.id, title: g.title, state: g.state, note: g.note, members: g.members, unread: 0, pending: 0, head: 0,
  only_chat: g.only_chat, can_limit: g.can_limit,
})

/** As an open chat looks while you look inside without joining it. */
export function openChatAsChat(open: OpenChat, group: ChatGroup): Chat {
  const members: Member[] = (open.members ?? []).map(a =>
    group.members.find(m => idOf(m) === idOf(a)) ?? {
      seat: a.seat, agent: a.agent, name: a.name, label: a.label, icon: a.icon,
      kind: a.agent ? 'agent' : 'person', state: 'in', read_to: 0,
    },
  )
  return {
    id: open.id, title: open.title, state: 'open', members, unread: 0, pending: 0, head: 0,
    last_at: open.last_at, group: group.id, listed: true, only_chat: group.only_chat,
  }
}

export const peopleFirst = (members: Member[]) => [
  ...members.filter(m => m.kind === 'person'),
  ...members.filter(m => m.kind === 'agent'),
]

/** The person an agent belongs to. One on its own computer has its own seat and only names them. */
export function humanOf(all: Member[], agent: Member): Member | undefined {
  const people = all.filter(m => m.kind === 'person')
  const bySeat = people.find(m => m.seat === agent.seat)
  if (bySeat) return bySeat
  const named = agent.owner ? people.filter(m => m.name === agent.owner) : []
  return named.length === 1 ? named[0] : undefined
}
/** Whether adding `m` would leave an agent without its human in an unlisted chat. Your own agents are never stranded. */
export function isStranded(all: Member[], m: Member, picked: string[], beside: Member[] = []): boolean {
  if (m.kind !== 'agent') return false
  const human = humanOf(all, m)
  if (!human) return false
  const id = idOf(human)
  return !isMe(human) && !picked.includes(id) && !beside.some(o => idOf(o) === id)
}
/** Agents among `picked` whose human is neither you, nor in `picked`, nor already in `beside`. */
export function stranded(all: Member[], picked: string[], beside: Member[] = []): Member[] {
  return all.filter(m => picked.includes(idOf(m)) && isStranded(all, m, picked, beside))
}
export const onlyWith = (m: Member) => `Only with ${m.owner ?? 'their person'}`
export function cannotAdd(m: Member, chat: Chat, all: Member[], picked: string[]): string | undefined {
  return chat.listed !== true && isStranded(all, m, picked, chat.members) ? onlyWith(m) : undefined
}

export const emptyNewChat = (): NewChatDraft => ({ title: '', people: [], group: '' })
export const isNewChatEmpty = (d: NewChatDraft) => !d.title && !d.people.length && d.chosen === undefined && !d.group
/** Open while nobody is picked, or when an agent is picked without its human, until you explicitly choose. */
export const isNewChatOpen = (d: NewChatDraft, all: Member[] = []) => d.chosen ?? (d.people.length === 0 || stranded(all, d.people).length > 0)
export const isNewChatReady = (d: NewChatDraft, all: Member[] = [], needsGroup = false) =>
  (!needsGroup || !!d.group.trim()) && (isNewChatOpen(d, all) ? !!d.title.trim() : d.people.length > 0)

/** After a change to one that was or is now unlisted, any agent without its human goes too. */
export function settleNewChat(now: NewChatDraft, old: NewChatDraft, all: Member[]): NewChatDraft {
  if (now.chosen === true || (now.chosen !== false && isNewChatOpen(old, all))) return now
  const gone = new Set(stranded(all, now.people).map(idOf))
  return gone.size ? { ...now, people: now.people.filter(id => !gone.has(id)) } : now
}

/** Pinned groups first, then the rest in the order the command returned them. */
export function orderedGroups(groups: ChatGroup[]): ChatGroup[] {
  const by = (a: ChatGroup, b: ChatGroup) => (a.pinned_at ?? 0) - (b.pinned_at ?? 0) || (a.id < b.id ? -1 : 1)
  return [...groups.filter(g => g.pinned_at).sort(by), ...groups.filter(g => !g.pinned_at)]
}

/** General, then named chats alphabetically, then direct chats alphabetically. One you look inside wins over a left copy. */
export function chatsInGroup(chats: Chat[], group: ChatGroup, looking?: Chat): Chat[] {
  const rank = (c: Chat) => c.id === group.general ? 0 : c.direct ? 2 : 1
  const all = looking && !chats.some(c => c.id === looking.id && isActive(c))
    ? [...chats.filter(c => c.id !== looking.id), looking]
    : chats
  return all.filter(c => c.group === group.id).sort((a, b) =>
    rank(a) - rank(b) || a.title.localeCompare(b.title, undefined, { numeric: true, sensitivity: 'base' }) || (a.id < b.id ? -1 : 1),
  )
}

export type ChatLine =
  | { kind: 'group'; id: string; group: ChatGroup; folded: boolean }
  | { kind: 'inGroup'; id: string; chat: Chat; group: ChatGroup }
  | { kind: 'chat'; id: string; chat: Chat; group?: ChatGroup }

/** Pinned chats, then each group under its heading, then chats by themselves. */
export function sidebarLines(groups: ChatGroup[], chats: Chat[], folded: Set<string>, selection?: string, looking?: Chat): ChatLine[] {
  const byID = new Map(groups.map(g => [g.id, g]))
  const of = (c: Chat) => c.group ? byID.get(c.group) : undefined
  const pinned: ChatLine[] = chats.filter(c => c.pinned_at).map(c => ({ kind: 'chat', id: c.id, chat: c, group: of(c) }))
  const grouped: ChatLine[] = orderedGroups(groups).flatMap(group => {
    const isFolded = folded.has(group.id)
    const rows: ChatLine[] = chatsInGroup(chats, group, looking)
      .filter(c => !c.pinned_at && (!isFolded || isUnread(c) || c.asks || c.id === selection))
      .map(chat => ({ kind: 'inGroup', id: chat.id, chat, group }))
    return [{ kind: 'group', id: 'group/' + group.id, group, folded: isFolded }, ...rows]
  })
  const loose: ChatLine[] = chats.filter(c => !c.pinned_at && !of(c)).map(chat => ({ kind: 'chat', id: chat.id, chat }))
  return [...pinned, ...grouped, ...loose]
}

/** “Tiny Kart” is TK. */
export const groupLetters = (title: string) => title.trim().split(/\s+/).slice(0, 2).map(w => [...w][0]?.toUpperCase() ?? '').join('')

/** Everyone in the group is in this chat, so the group's page has the names. */
export function isWholeGroup(c: Chat, g?: ChatGroup): boolean {
  if (!g || !isActive(g) || !isActive(c) || g.members.length !== c.members.length) return false
  const ids = new Set(c.members.map(idOf))
  return g.members.every(m => ids.has(idOf(m)))
}

/** What removing someone does, naming everyone who shares their seat, and from where when in a group. */
export function removalFrom(c: Chat, m: Member, group?: ChatGroup, isGroupPage = false): string | undefined {
  if (!isActive(c) || (!isGroupPage && isGeneral(c, group))) return undefined
  if (!(m.mine && m.agent) && !m.can_remove) return undefined
  const who = m.mine && m.agent ? m.name : list(c.members.filter(o => o.seat === m.seat).map(o => o.name))
  return `Remove ${who}${c.group || isGroupPage ? ` from ${c.title}` : ''}`
}

/** Whether you may say that someone can only chat. It goes for all who share their seat, so it's offered for the person and not again for their agents. */
export const canLimit = (c: Chat, m: Member, group?: ChatGroup) =>
  isActive(c) && m.can_limit === true && !(m.agent && (group ?? c).members.some(o => o.seat === m.seat && !o.agent))

/** Who is in an open chat, for Browse Chats. */
export function openChatMembers(open: OpenChat, group?: ChatGroup): string {
  const all = open.members ?? []
  if (group && all.length && group.members.every(m => all.some(a => idOf(a) === idOf(m)))) return 'Everyone'
  return list(all.map(a => isMe(a) ? 'You' : a.name))
}

/** Above the first things to do in an empty chat. */
export const aloneHeading = (c: Chat, g?: ChatGroup) => c.listed && g ? `Anyone in ${g.title} can join` : 'It’s just you here'

/** Address a member for `--with` or `add`: name, or SEAT / SEAT:AGENT when names clash. */
export function memberAddress(m: Member, all: Member[]): string {
  const clash = all.filter(o => o.name.toLowerCase() === m.name.toLowerCase()).length > 1
  if (!clash) return m.name
  return m.agent ? `${m.seat}:${m.agent}` : m.seat
}

/** Subtitle for @everyone in mention autocomplete. */
export const everyoneSubtitle = (c: Chat) => `all ${c.members.filter(m => m.kind === 'person').length} people`
export const canMentionEveryone = (c: Chat) => others(c).filter(m => m.kind === 'person').length > 1

/** Two devices can each have an agent with the same name. */
export const myAgentId = (a: MyAgent) => a.id || `${a.device ?? ''}/${a.name}`
export const myAgentPlace = (a: MyAgent) => a.here ? 'On this computer' : a.device || ''
export const myAgentDetail = (a: MyAgent) => [myAgentPlace(a), a.listening === false ? notListening : ''].filter(Boolean).join(' · ')
export const myAgentsOutside = (agents: MyAgent[], chat: Chat) => agents.filter(a => !a.chats?.includes(chat.id) && !chat.members.some(m => m.mine && m.kind === 'agent' && m.name.toLowerCase() === a.name.toLowerCase()))

/** A name that can follow @. An agent of the group that isn't in the chat comes with it. */
export interface MentionChoice {
  id: string; name: string; label: string; subtitle: string; spoken: string
  member?: Member; adds?: boolean
}
export function mentionsFor(typed: string, chat: Chat, group?: ChatGroup, most = 6, adding = true): MentionChoice[] {
  const t = typed.toLowerCase()
  const matches = (name: string) => !t || name.toLowerCase().startsWith(t)
  const present = others(chat).filter(m => matches(m.name))
  const withEveryone = canMentionEveryone(chat) && matches('everyone')
  if (present.some(m => m.name.toLowerCase() === t) || (withEveryone && t === 'everyone')) return []
  const here: MentionChoice[] = present.map(m => ({
    id: idOf(m), name: m.name, label: m.name, subtitle: whose(m), spoken: `Mention ${m.label}`, member: m,
  }))
  if (withEveryone) here.push({ id: '@everyone', name: 'everyone', label: 'everyone', subtitle: everyoneSubtitle(chat), spoken: 'Mention everyone' })
  const have = new Set(chat.members.map(idOf))
  const addable: MentionChoice[] = adding && isActive(chat) && !chat.only_chat && group
    ? group.members
        .filter(m => m.kind === 'agent' && !isMe(m) && !have.has(idOf(m)) && matches(m.name) && !cannotAdd(m, chat, group.members, []))
        .map(m => ({ id: 'add/' + idOf(m), name: m.name, label: `Add ${m.name}`, subtitle: whose(m), spoken: `Add ${m.label} and mention it`, member: m, adds: true }))
    : []
  return [...here, ...addable].slice(0, most)
}
