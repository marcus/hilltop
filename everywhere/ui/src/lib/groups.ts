import clearDay from '../from-apps/clear-day.json' with { type: 'json' }
import { isActive, isMe, isUnread, list, notListening, others, whose } from './chats.ts'
import { idOf } from './icons.ts'
import type { Author, Chat, ChatGroup, GroupIcon, Member, MyAgent, NewChatDraft, NewGroupDraft, Open, OpenChat } from './types'

// How groups and their chats read, matching Groups.swift and ChatStore+Groups.swift.

export const isOpenChat = (c: Chat) => c.state === 'open'
export const canWrite = (c: Chat) => isActive(c) || isOpenChat(c)
export const isGeneral = (c: Chat, g?: ChatGroup) => !!g && isActive(g) && g.general === c.id
export const isListed = (c: Chat, g?: ChatGroup) => c.listed === true || isGeneral(c, g)

const isIn = (m: Member) => m.state === 'in'
/** People see one kind of group, with one chat or many. So a chat by itself is one too, once it has a name or three people. */
export const isAlone = (c: Chat) => !c.group && !isOpenChat(c) && (c.automatic_title !== true || c.members.filter(m => m.kind === 'person' && isIn(m)).length > 2)
export const aloneID = (c: Chat) => 'g' + c.id
export const aloneGroup = (c: Chat): ChatGroup => ({
  id: aloneID(c), title: c.title, automatic_title: c.automatic_title, server: c.server, state: c.state, note: c.note, members: c.members,
  general: c.id, chats: [c.id], pinned_at: c.pinned_at, since: c.since, changed: c.changed, icon: c.icon, alone: true,
})
/** Every group there is: those with chats of their own, and the chats by themselves. */
export const everyGroup = (groups: ChatGroup[], chats: Chat[]) => [...groups, ...chats.filter(isAlone).map(aloneGroup)]

/** A group is kept the way a chat is, with everyone in it. This is that chat, for all that shows people. */
export const groupRoom = (g: ChatGroup): Chat => ({
  id: g.id, title: g.title, state: g.state, note: g.note, members: g.members, unread: 0, pending: 0, head: 0,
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
    last_at: open.last_at, group: group.id, listed: true,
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
/** Whether adding `m` would leave an agent without its human in a chat for a few. Your own agents are never stranded. */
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
export const isNewChatEmpty = (d: NewChatDraft) => !d.title && !d.people.length && !d.picks && !d.group
export const isNewChatReady = (d: NewChatDraft, needsGroup = false) =>
  (!needsGroup || !!d.group.trim()) && !!d.title.trim() && (!d.picks || d.people.length > 0)
/** Someone's agent can only be in a chat for a few with its person. So it goes when they do. */
export function settleNewChat(now: NewChatDraft, all: Member[]): NewChatDraft {
  const gone = new Set(now.picks ? stranded(all, now.people).map(idOf) : [])
  return gone.size ? { ...now, people: now.people.filter(id => !gone.has(id)) } : now
}
export const emptyNewGroup = (): NewGroupDraft => ({ title: '', people: [], agents: [], username: '' })
export const isNewGroupEmpty = (d: NewGroupDraft) => !d.title && !d.people.length && !d.agents.length && !d.username

const by = (a: string, b: string) => a.localeCompare(b, undefined, { numeric: true, sensitivity: 'base' })
/** Pinned groups first, then by when you came to be in them. Nothing moves when someone writes. */
export function orderedGroups(groups: ChatGroup[]): ChatGroup[] {
  return [...groups].sort((a, b) => Number(!a.pinned_at) - Number(!b.pinned_at) || (a.pinned_at ?? 0) - (b.pinned_at ?? 0) || (a.since ?? 0) - (b.since ?? 0) || (a.id < b.id ? -1 : 1))
}

/** General, then named chats, then direct chats, each by name. One you look inside wins over a left copy. */
export function chatsInGroup(chats: Chat[], group: ChatGroup, looking?: Chat): Chat[] {
  if (group.alone) return chats.filter(c => c.id === group.general)
  const rank = (c: Chat) => c.id === group.general ? 0 : c.direct ? 2 : 1
  const all = looking && !chats.some(c => c.id === looking.id && isActive(c))
    ? [...chats.filter(c => c.id !== looking.id), looking]
    : chats
  return all.filter(c => c.group === group.id).sort((a, b) => rank(a) - rank(b) || by(a.title, b.title) || (a.id < b.id ? -1 : 1))
}
/** The same without direct chats, which stand under People. */
export const roomsIn = (chats: Chat[], group: ChatGroup, looking?: Chat) => chatsInGroup(chats, group, looking).filter(c => !c.direct)
/** The one chat of a group that has no other, as far as you can see. The group is that chat then. */
export function onlyChat(chats: Chat[], group: ChatGroup, looking?: Chat): Chat | undefined {
  const rooms = roomsIn(chats, group, looking)
  return rooms.length === 1 && !group.joinable ? rooms[0] : undefined
}

export type ChatLine =
  /** With `only`, that chat is all there is to the group, and has no line of its own. */
  | { kind: 'group'; id: string; group: ChatGroup; only?: Chat }
  | { kind: 'inGroup'; id: string; chat: Chat; group: ChatGroup }
  /** How many chats a folded group hides, or how many more there are to join. */
  | { kind: 'folded' | 'joinable'; id: string; group: ChatGroup; count: number }
  /** The heading over direct chats, and those. `group` tells two of one name apart. */
  | { kind: 'people'; id: string }
  | { kind: 'person'; id: string; chat: Chat; group?: ChatGroup }
  | { kind: 'chat'; id: string; chat: Chat; group?: ChatGroup }

/** Pinned chats, then each group with its chats, then the people you write to. */
export function sidebarLines(groups: ChatGroup[], chats: Chat[], folded: Set<string>, selection?: string, looking?: Chat): ChatLine[] {
  const all = everyGroup(groups, chats), byID = new Map(all.map(g => [g.id, g]))
  const of = (c: Chat) => c.group ? byID.get(c.group) : undefined
  const loose = (c: Chat) => !of(c) && !isAlone(c)
  const pinned: ChatLine[] = chats.filter(c => c.pinned_at && !isAlone(c)).map(c => ({ kind: 'chat', id: c.id, chat: c, group: of(c) }))
  const grouped = orderedGroups(all).flatMap((group): ChatLine[] => {
    const only = onlyChat(chats, group, looking), head: ChatLine = { kind: 'group', id: 'group/' + group.id, group, only }
    if (only) return [head]
    const rooms = roomsIn(chats, group, looking).filter(c => !c.pinned_at), isFolded = folded.has(group.id)
    const shown = isFolded ? rooms.filter(c => isUnread(c) || c.asks || c.id === selection) : rooms, hidden = rooms.length - shown.length
    // The one you look inside has a line already.
    const more = (group.joinable ?? 0) - rooms.filter(isOpenChat).length
    return [
      head, ...shown.map((chat): ChatLine => ({ kind: 'inGroup', id: chat.id, chat, group })),
      ...(hidden ? [{ kind: 'folded' as const, id: 'folded/' + group.id, group, count: hidden }] : []),
      ...(!isFolded && more > 0 && isActive(group) ? [{ kind: 'joinable' as const, id: 'joinable/' + group.id, group, count: more }] : []),
    ]
  })
  const people = chats.filter(c => !c.pinned_at && (loose(c) || of(c) && c.direct)).sort((a, b) => by(a.title, b.title) || (a.id < b.id ? -1 : 1))
  const twice = (c: Chat) => people.some(o => o !== c && !by(o.title, c.title))
  return [
    ...pinned, ...grouped,
    ...(people.length ? [{ kind: 'people' as const, id: 'people' }] : []),
    ...people.map((chat): ChatLine => ({ kind: 'person', id: chat.id, chat, group: twice(chat) ? of(chat) : undefined })),
  ]
}
/** The chats these lines open, from top to bottom. */
export const chatsOf = (lines: ChatLine[]): Chat[] => [...new Set(lines.flatMap(l => (l.kind === 'group' ? l.only : 'chat' in l ? l.chat : undefined) ?? []))]

/** How many are in it, whoever is around. */
export function countLine(members: Member[]): string {
  const all = members.filter(isIn), agents = all.filter(m => m.kind === 'agent').length, people = all.length - agents
  return [`${people} ${people === 1 ? 'person' : 'people'}`, agents ? `${agents} ${agents === 1 ? 'agent' : 'agents'}` : ''].filter(Boolean).join(', ')
}

/** The colors there are for a group's letters, by the names the command knows. */
export const tileColors = clearDay.tileNames.map((name, i) => ({ name, color: clearDay.tiles[i]! }))
/** The one someone chose, or its usual one. That comes from its ID, so everyone sees the same. */
export const tileColor = (g: { id: string; icon?: GroupIcon }) =>
  tileColors.find(c => c.name === g.icon?.color) ?? tileColors[[...Array(g.id.length).keys()].reduce((n, i) => n + g.id.charCodeAt(i), 0) % tileColors.length]!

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

/** One of a group's chats on its page: yours, or one you can join. */
export interface Room { id: string; title: string; listed: boolean; who: string; /** Once you're in it. */ chat?: Chat; open?: OpenChat }
/** Who is in a chat of a group, with you first. */
export function whoIsIn(members: (Author | Member)[], group: ChatGroup): string {
  if (members.length && group.members.every(m => members.some(a => idOf(a) === idOf(m)))) return 'Everyone'
  return list([...members.filter(isMe).map(() => 'You'), ...members.filter(a => !isMe(a)).map(a => a.name)])
}
/** All chats of a group that you can open or join, General first. */
export function roomsOf(group: ChatGroup, chats: Chat[], open: OpenChat[] = []): Room[] {
  const mine = roomsIn(chats, group).filter(c => isActive(c) || !isActive(group))
  const rooms: Room[] = [
    ...mine.map(c => ({ id: c.id, title: group.alone ? 'General' : c.title, listed: isListed(c, group), who: isGeneral(c, group) ? 'Everyone' : whoIsIn(c.members.filter(isIn), group), chat: c })),
    ...open.filter(o => !mine.some(c => c.id === o.id)).map(o => ({ id: o.id, title: o.title, listed: true, who: whoIsIn(o.members ?? [], group), open: o })),
  ]
  return rooms.sort((a, b) => Number(b.id === group.general) - Number(a.id === group.general) || by(a.title, b.title))
}

/** Someone you share a chat with, as in the newest of them. */
export interface Known { contact: string; name: string; member: Member; room: Chat }
export function knownPeople(groups: ChatGroup[], chats: Chat[]): Known[] {
  const rooms = [...groups.map(g => ({ ...groupRoom(g), since: g.since })), ...chats.filter(c => !c.group)].filter(isActive).sort((a, b) => (a.since ?? 0) - (b.since ?? 0))
  const own = new Set(rooms.flatMap(c => c.members.filter(isMe).map(m => m.contact))), out = new Map<string, Known>()
  for (const room of rooms) for (const member of room.members)
    if (member.kind === 'person' && isIn(member) && !isMe(member) && member.contact && !own.has(member.contact)) out.set(member.contact, { contact: member.contact, name: member.name, member, room })
  return [...out.values()].sort((a, b) => by(a.name, b.name))
}
/** The chat between you and one other person, wherever it is. */
export const directWith = (chats: Chat[], contact: string) => chats.find(c =>
  isActive(c) && (c.direct || !c.group && !isAlone(c)) && c.members.length === 2 && others(c)[0]?.kind === 'person' && others(c)[0]!.contact === contact)

/** Above the first things to do in an empty chat. */
export function aloneHeading(c: Chat, g?: ChatGroup, invited: string[] = []): string {
  if (invited.length) return `${list(invited)} ${invited.length > 1 ? 'are' : 'is'} invited`
  return c.listed && g && !g.alone && !isGeneral(c, g) ? `Anyone in ${g.title} can join` : 'It’s just you here'
}
/** Whom an open invitation is for, if it's for someone. */
export const invited = (l: Open) => l.for_person?.name ?? (l.for_username ? '@' + l.for_username : undefined)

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
  const addable: MentionChoice[] = adding && isActive(chat) && group
    ? group.members
        .filter(m => m.kind === 'agent' && !isMe(m) && !have.has(idOf(m)) && matches(m.name) && !cannotAdd(m, chat, group.members, []))
        .map(m => ({ id: 'add/' + idOf(m), name: m.name, label: `Add ${m.name}`, subtitle: whose(m), spoken: `Add ${m.label} and mention it`, member: m, adds: true }))
    : []
  return [...here, ...addable].slice(0, most)
}
