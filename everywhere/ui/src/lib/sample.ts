import { isGone, isMe, withoutWords } from './chats'
import type { Account, Device, Email } from './devices'
import { idOf } from './icons'
import type { Attention, Author, Chat, ChatGroup, Member, Message, MyAgent, Open, OpenChat, PersonalInvitation } from './types'

// Compact sample states for inspecting screens in dev (?sample=groups, many, agents-many, agents-absent, deleted-thread, asked, asked-first, note, invite-account).
// Never included in production builds (hilltop.ts only loads this under import.meta.env.DEV).

class SampleError extends Error {
  code: string
  constructor(code: string, message: string) { super(message); this.code = code }
}

const at = (h: number, m: number, daysAgo = 0) => {
  const d = new Date(); d.setDate(d.getDate() - daysAgo); d.setHours(h, m, 0, 0); return d.getTime()
}
const person = (seat: string, name: string, icon: string, more: Partial<Member> = {}): Member => ({
  seat, name, label: name, icon, kind: 'person', state: 'in', read_to: 10, contact: 'ck-' + seat, ...more,
})
const agent = (seat: string, name: string, owner: string, icon: string, more: Partial<Member> = {}): Member => ({
  seat, agent: name, name, label: `${name} (${owner}’s agent)`, icon, kind: 'agent', owner, state: 'in', read_to: 10, ...more,
})
const authorOf = (m: Member): Author => ({ seat: m.seat, agent: m.agent, name: m.name, label: m.label, icon: m.icon, mine: m.mine })

export type SampleKind = 'groups' | 'many' | 'agents-many' | 'agents-absent' | 'agents-none' | 'deleted-thread' | 'asked' | 'asked-first' | 'note' | 'invite-account'

interface State {
  groups: ChatGroup[]; chats: Chat[]; elsewhere: Chat[]; messages: Record<string, Message[]>
  links: Record<string, Open[]>; attention: Record<string, Attention>; mine: MyAgent[]
  account: Account; devices: Device[]; email: Email; invitations: PersonalInvitation[]; seq: number
}

function makeSeed(kind: SampleKind): State {
  const signedIn = kind === 'asked' || kind === 'asked-first' || kind === 'note' || kind === 'invite-account'
  const account: Account = signedIn
    ? { signed_in: true, username: 'sam', device_id: 'd-1', device_name: 'Sam’s Laptop', device_kind: 'linux', open_to_invitations: kind !== 'note', ask_invitations: kind === 'note' ? true : undefined }
    : { signed_in: false }
  const devices: Device[] = signedIn ? [
    { id: 'd-1', name: 'Sam’s Laptop', kind: 'linux', last_seen_at: Date.now(), current: true },
    { id: 'd-2', name: 'Sam’s iPhone', kind: 'iphone', last_seen_at: Date.now() - 30 * 60_000 },
  ] : []
  const email: Email = { email: 'sam@example.org', enabled: true }
  const invitations: PersonalInvitation[] = kind === 'asked' ? [
    { id: 'inv-1', group_title: 'Comic Reader', from: 'Juniper', username: 'juniper', at: Date.now() - 120_000 },
    { id: 'inv-2', group_title: 'Tuesday game jam and the level editor everyone asks for', from: 'Kit', username: 'kit-from-the-workshop', at: Date.now() - 600_000 },
  ] : kind === 'asked-first' ? [
    { id: 'inv-1', group_title: 'Comic Reader', from: 'Juniper', username: 'juniper', at: Date.now() - 120_000 },
  ] : []

  const sam = person('s-sam', 'Sam', 'bird-9', { mine: true, invited_by: 'Robin' })
  const wren = agent('s-sam', 'Wren', 'Sam', 'sky-19', { mine: true })
  const robin = person('s-robin', 'Robin', 'bird-50')
  const finch = agent('s-robin', 'Finch', 'Robin', 'sky-9', kind === 'agents-absent' ? { listening: false } : {})
  const scout = agent('s-sam', 'Scout', 'Sam', 'sky-5', { mine: true, device_name: 'Workshop desktop', waiting: true })
  const lee = person('s-lee', 'Lee', 'bird-7', { invited_by: 'Robin', can_remove: true })
  const kit = person('s-kit', 'Kit', 'bird-18', { invited_by: 'Robin', can_remove: true })
  const juniper = person('s-juniper', 'Juniper', 'bird-3')
  const pip = agent('s-juniper', 'Pip', 'Juniper', 'sky-18')
  const noor = person('s-noor', 'Noor', 'bird-13')
  const mika = person('s-mika', 'Mika', 'bird-6')

  const mine: MyAgent[] = kind === 'agents-none' ? [] : kind === 'agents-many' ? [
    { id: 'a-wren', name: 'Wren', icon: 'sky-19', here: true, listening: true },
    { id: 'a-scout', name: 'Scout', icon: 'sky-5', device: 'Workshop desktop' },
    { id: 'a-pip', name: 'Pip', icon: 'sky-18', device: 'Laptop upstairs' },
    { id: 'a-finch', name: 'Finch', icon: 'sky-9', here: true, listening: false },
    { id: 'a-long', name: 'A very long name for an agent', icon: 'sky-10', device: 'Workshop desktop' },
  ] : [
    { id: 'a-wren', name: 'Wren', icon: 'sky-19', here: true, listening: true },
    { id: 'a-scout', name: 'Scout', icon: 'sky-5', device: 'Workshop desktop' },
  ]

  const kartPeople = kind === 'agents-absent' ? [sam, wren, scout, robin, finch, lee, kit] : [sam, wren, robin, finch, lee, kit]
  const messages: Record<string, Message[]> = {}, chats: Chat[] = [], elsewhere: Chat[] = [], groups: ChatGroup[] = [], links: Record<string, Open[]> = {}, attention: Record<string, Attention> = {}
  const add = (id: string, title: string, group: ChatGroup | undefined, members: Member[], opts: { open?: boolean; direct?: boolean; unread?: number; away?: boolean; mode?: string }, said: [Member, string, number, Partial<Message>?][]) => {
    const ms: Message[] = said.map(([who, text, time, extra], i) => ({ id: `${id}-${i + 1}`, chat: id, pos: i + 1, at: time, kind: 'message', from: authorOf(who), text, in_chat: true, ...extra }))
    const unread = opts.unread ?? 0, head = ms.length
    const c: Chat = { id, title, state: 'active', members: members.map(m => ({ ...m, read_to: Math.max(0, head - (isMe(m) ? unread : 0)) })), last: ms.at(-1), unread, pending: 0, head, last_at: ms.at(-1)?.at ?? at(9, 0), group: group?.id, listed: opts.open ? true : undefined, direct: opts.direct ? true : undefined, agents_paused: true }
    ;(opts.away ? elsewhere : chats).push(c); messages[id] = ms; attention[id] = { mode: opts.mode ?? 'people' }
  }

  if (kind === 'asked-first') return { groups, chats, elsewhere, messages, links, attention, mine: [], account, devices, email, invitations, seq: 1 }

  if (kind === 'many') {
    const gNames = ['Tiny Kart', 'Pocket Synth', 'Comic Reader', 'Tuesday game jam and the level editor everyone asks for', 'Weather Map']
    const cTitles = ['General', 'Sound', 'Track ideas', 'Friday build', 'Menu screens', 'Screenshots']
    gNames.forEach((gName, gi) => {
      const g: ChatGroup = { id: `g-${gi}`, title: gName, state: 'active', members: kartPeople, general: `g${gi}-0`, changed: 1 }
      groups.push(g)
      cTitles.forEach((title, ci) => add(`g${gi}-${ci}`, title, g, ci === 2 ? [sam, lee, kit] : kartPeople, { open: ci !== 2, unread: ci === 1 && gi < 2 ? 1 : 0 }, [[lee, 'See you on Friday.', at(9, 10, gi)]]))
      add(`g${gi}-robin`, 'Robin', g, [sam, robin], { direct: true }, [[robin, 'See you there.', at(8, 10, gi)]])
    })
    add('mika', 'Mika', undefined, [mika, sam], {}, [[mika, 'I pushed the new title screen.', at(8, 55)]])
    return { groups, chats, elsewhere, messages, links, attention, mine, account, devices, email, invitations, seq: 1 }
  }

  const kart: ChatGroup = { id: 'g-kart', title: 'Tiny Kart', state: 'active', members: kartPeople, general: 'kart', changed: 1 }
  const synth: ChatGroup = { id: 'g-synth', title: 'Pocket Synth', state: 'active', members: [juniper, pip, sam], general: 'synth', changed: 1 }
  groups.push(kart, synth)

  const kartTalk: Message[] = [
    { id: 'k1', chat: 'kart', pos: 1, at: at(9, 38), kind: 'message', from: authorOf(robin), text: 'The kart slides wide on the last corner. Can we fix that before Friday’s build?', in_chat: true, replies: { count: 1, last_at: at(9, 42), from: [authorOf(lee)] } },
    { id: 'k4', chat: 'kart', pos: 2, at: at(9, 46), kind: 'message', from: authorOf(finch), text: 'Raise the drift grip to 0.7 for 94% clean laps.', in_chat: true },
    { id: 'k8', chat: 'kart', pos: 3, at: at(9, 49), kind: 'message', from: authorOf(sam), text: 'Second one it is. @Wren, can you update the tuning?', in_chat: true, mentions: [authorOf(wren)], seen_by_refs: [{ seat: wren.seat, agent: wren.agent }] },
    { id: 'k9', chat: 'kart', pos: 4, at: at(9, 49), kind: 'opened', text: 'Lee started Trailer', opened: { chat: 'trailer', title: 'Trailer' } },
  ]
  chats.push({ id: 'kart', title: 'General', state: 'active', members: kartPeople.map(m => ({ ...m, read_to: 4 })), last: kartTalk[2], unread: 0, pending: 0, head: 4, last_at: at(9, 49), group: kart.id, listed: true, agents_paused: true })
  messages['kart'] = kartTalk
  messages['kart/k1'] = [kartTalk[0]!, { id: 'k3', chat: 'kart', pos: 2, at: at(9, 42), kind: 'message', from: authorOf(lee), text: 'I can widen the corner in Blender tonight.', thread: 'k1', in_chat: false }]
  attention['kart'] = { mode: 'people' }
  links['g-kart'] = [{ id: 'l-1', history: 'now', state: 'open', mine: true, made_by: 'Sam', expires: Date.now() + 14 * 86_400_000 }]

  add('sound', 'Sound', kart, kind === 'agents-absent' ? [sam, scout, robin, lee] : [sam, robin, lee], { open: true, unread: 2, mode: 'mentions' }, [[sam, 'The engine loop is in.', at(9, 5)], [robin, 'Fixed, and the skid is softer now.', at(9, 40)]])
  add('tracks', 'Track ideas', kart, [sam, lee, kit], { mode: 'everything' }, [[lee, 'What about a track through the windmill?', at(16, 2, 1)]])
  add('robin', 'Robin', kart, [sam, robin], { direct: true, unread: 1, mode: 'everything' }, [[robin, 'Yes! I’ll bring the controllers.', at(9, 44)]])
  add('synth', 'General', synth, [juniper, pip, sam], { open: true }, [[juniper, 'The knobs turn with one finger now.', at(18, 40, 1)]])
  add('trailer', 'Trailer', kart, [lee, kit], { open: true, away: true }, [[lee, 'Thirty seconds, no more.', at(9, 49)]])
  add('sketchpad', 'Sketchpad app', undefined, [noor, sam], { unread: 1 }, [[noor, 'Undo works across layers now.', at(9, 12)]])
  add('mika', 'Mika', undefined, [mika, sam], {}, [[mika, 'I pushed the new title screen.', at(8, 55)]])

  if (kind === 'deleted-thread') {
    kartTalk[2]!.replies = { count: 1, last_at: at(9, 50), from: [authorOf(robin)] }
    messages['kart/k8'] = [kartTalk[2]!, { id: 'k10', chat: 'kart', pos: 5, at: at(9, 50), kind: 'message', from: authorOf(robin), text: 'The second one, with the bridge.', thread: 'k8', in_chat: false }]
  }
  return { groups, chats, elsewhere, messages, links, attention, mine, account, devices, email, invitations, seq: 1 }
}

let state: State | undefined
const clone = <T>(v: T): T => structuredClone(v)
const sampleKind = (): SampleKind => {
  const p = typeof location !== 'undefined' ? new URLSearchParams(location.search).get('sample') : null
  const valid: SampleKind[] = ['groups', 'many', 'agents-many', 'agents-absent', 'agents-none', 'deleted-thread', 'asked', 'asked-first', 'note', 'invite-account']
  return valid.includes(p as SampleKind) ? (p as SampleKind) : 'groups'
}
const getState = () => (state ??= makeSeed(sampleKind()))

/** Read-only screen data plus minimal preview actions for dev-mode visual checks. */
export function runSample(args: string[]): unknown {
  const s = getState(), cmd = args[0], pos: string[] = [], flags: Record<string, string> = {}
  for (let i = 1; i < args.length; i++) {
    const a = args[i]!
    if (a.startsWith('--')) { const eq = a.indexOf('='); if (eq > 0) flags[a.slice(2, eq)] = a.slice(eq + 1); else if (!['local', 'unlisted', 'also-to-chat', 'from-json'].includes(a.slice(2))) flags[a.slice(2)] = args[++i] ?? 'true' }
    else pos.push(a)
  }
  const chat = (id: string) => s.chats.find(c => c.id === id) ?? s.elsewhere.find(c => c.id === id)
  switch (cmd) {
    case 'name': return { name: 'Sam', icon: 'bird-9' }
    case 'account':
      if (pos[0] === 'invitations') { s.account.open_to_invitations = pos[1] === 'on'; s.account.ask_invitations = undefined }
      return clone(s.account)
    case 'devices': return { devices: clone(s.devices) }
    case 'email': return clone(s.email)
    case 'invitations': return clone(s.invitations)
    case 'agents': return clone(s.mine)
    case 'groups': return clone(s.groups)
    case 'chats': return clone(s.chats)
    case 'messages': return clone(s.messages[flags.thread ? `${pos[0]}/${flags.thread}` : pos[0]!] ?? [])
    case 'threads': return []
    case 'shared': return { items: [], kinds: [] }
    case 'links': return clone(s.links[pos[0]!] ?? [])
    case 'wake': return clone(s.attention[pos[0]!] ?? { mode: 'people' })
    case 'browse':
      return clone([...s.chats, ...s.elsewhere].filter(c => c.group === pos[0] && c.listed).map<OpenChat>(c => ({
        id: c.id, title: c.title, members: c.members.map(authorOf), count: c.members.length, last_at: c.last_at, joined: s.chats.some(o => o.id === c.id) || undefined,
      })))
    case 'bring': {
      const c = chat(pos[0]!), a = s.mine.find(o => o.id === pos[1] || o.name.toLowerCase() === pos[1]?.toLowerCase())
      if (!c || !a) throw new SampleError('no_agent', 'Agent not found.')
      const me = c.members.find(isMe) ?? person('s-sam', 'Sam', 'bird-9', { mine: true })
      const m: Member = { seat: me.seat, agent: a.name, name: a.name, label: `${a.name} (${me.name}’s agent)`, icon: a.icon, kind: 'agent', owner: me.name, mine: true, state: 'in', read_to: c.head, device_name: a.here ? undefined : a.device, waiting: a.here ? undefined : true }
      if (!c.members.some(o => idOf(o) === idOf(m))) c.members.push(m)
      return clone(c)
    }
    case 'delete': {
      let deleted: Message | undefined
      for (const k of Object.keys(s.messages)) {
        if (k !== pos[0] && !k.startsWith(pos[0] + '/')) continue
        const list = s.messages[k]!, i = list.findIndex(m => m.id === pos[1])
        if (i >= 0) { deleted = withoutWords(list[i]!); if (isGone(deleted)) list.splice(i, 1); else list[i] = deleted }
      }
      if (!deleted) throw new SampleError('no_message', 'No message here has that ID.')
      return clone(deleted)
    }
    case 'ignore': s.invitations = s.invitations.filter(o => o.id !== pos[0]); return { ignored: true }
    case 'invite':
      if (flags.username?.toLowerCase() === 'nobody') throw new SampleError('no_user', `Nobody with that username can be invited.`)
      return flags.username ? { username: flags.username, state: 'sent' } : { id: `l-${++s.seq}`, url: `https://hilltop.example/join#${'a'.repeat(43)}` }
    case 'prompt': return { prompt: 'Join this Hilltop chat with `hilltop join`.' }
    default: return {}
  }
}
