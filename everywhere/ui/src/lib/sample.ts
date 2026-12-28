import { isGone, isMe, list, withoutWords } from './chats'
import type { Account, Device, Email } from './devices'
import { idOf } from './icons'
import type { Attention, Author, Chat, ChatGroup, Member, Message, MyAgent, Open, OpenChat, PersonalInvitation } from './types'

// Made-up chats and groups matching contract.md JSON, for trying Phase 2 screens before the Go side lands.
// Activated only when the URL has ?sample=groups or ?sample=many.

class SampleError extends Error {
  code: string
  constructor(code: string, message: string) { super(message); this.code = code }
}

const at = (h: number, m: number, daysAgo = 0) => {
  const d = new Date()
  d.setDate(d.getDate() - daysAgo)
  d.setHours(h, m, 0, 0)
  return d.getTime()
}

const person = (seat: string, name: string, icon: string, more: Partial<Member> = {}): Member => ({
  seat, name, label: name, icon, kind: 'person', state: 'in', read_to: 10, contact: 'ck-' + seat, ...more,
})
const agent = (seat: string, name: string, owner: string, icon: string, more: Partial<Member> = {}): Member => ({
  seat, agent: name, name, label: `${name} (${owner}’s agent)`, icon, kind: 'agent', owner, state: 'in', read_to: 10, ...more,
})
const authorOf = (m: Member): Author => ({ seat: m.seat, agent: m.agent, name: m.name, label: m.label, icon: m.icon, mine: m.mine })

interface State {
  groups: ChatGroup[]
  chats: Chat[]
  elsewhere: Chat[]
  messages: Record<string, Message[]>
  links: Record<string, Open[]>
  attention: Record<string, Attention>
  mine: MyAgent[]
  account: Account
  devices: Device[]
  email: Email
  invitations: PersonalInvitation[]
  seq: number
}

export type SampleKind = 'groups' | 'many' | 'agents-many' | 'agents-absent' | 'agents-none' | 'deleted-thread' | 'asked' | 'asked-first' | 'note' | 'invite-account'

function makeSeed(kind: SampleKind): State {
  const many = kind === 'many'
  const signedIn = kind === 'asked' || kind === 'asked-first' || kind === 'note' || kind === 'invite-account'
  const account: Account = signedIn
    ? {
        signed_in: true, username: 'sam', device_id: 'd-1', device_name: 'Sam’s Laptop', device_kind: 'linux',
        open_to_invitations: kind === 'asked' || kind === 'asked-first' || kind === 'invite-account',
        ask_invitations: kind === 'note' ? true : undefined,
      }
    : { signed_in: false }
  const devices: Device[] = signedIn ? [
    { id: 'd-1', name: 'Sam’s Laptop', kind: 'linux', last_seen_at: Date.now(), current: true },
    { id: 'd-2', name: 'Sam’s iPhone', kind: 'iphone', last_seen_at: Date.now() - 30 * 60_000 },
    { id: 'd-3', name: 'Workshop desktop', kind: 'linux', last_seen_at: Date.now() - 2 * 86_400_000 },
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
  const sorrel = agent('s-noor', 'Sorrel', 'Noor', 'sky-40')
  const mika = person('s-mika', 'Mika', 'bird-6')

  const mine: MyAgent[] = kind === 'agents-none' ? [] : kind === 'agents-many' ? [
    { name: 'Wren', icon: 'sky-19', here: true, listening: true },
    { name: 'Scout', icon: 'sky-5', device: 'Workshop desktop' },
    { name: 'Pip', icon: 'sky-18', device: 'Laptop upstairs', listening: true },
    { name: 'Finch', icon: 'sky-9', device: 'Laptop upstairs', listening: true },
    { name: 'Sorrel', icon: 'sky-40', device: 'Laptop upstairs', listening: true },
    { name: 'A very long name for an agent', icon: 'sky-10', device: 'Workshop desktop', listening: true },
  ] : [
    { name: 'Wren', icon: 'sky-19', here: true, listening: true },
    { name: 'Scout', icon: 'sky-5', device: 'Workshop desktop' },
  ]

  const kartPeople = kind === 'agents-absent' ? [sam, wren, scout, robin, finch, lee, kit] : [sam, wren, robin, finch, lee, kit]
  const synthPeople = [juniper, pip, sam]

  const buildChat = (id: string, title: string, group: ChatGroup | undefined, members: Member[], opts: { open?: boolean; direct?: boolean; unread?: number; auto?: boolean }, said: [Member, string, number, Partial<Message>?][]): [Chat, Message[]] => {
    const msgs: Message[] = said.map(([who, text, time, extra], i) => ({
      id: `${id}-${i + 1}`, chat: id, pos: i + 1, at: time, kind: 'message', from: authorOf(who), text, in_chat: true, ...extra,
    }))
    const unread = opts.unread ?? 0
    const head = msgs.length
    const ms = members.map(m => ({ ...m, read_to: Math.max(0, head - (isMe(m) ? unread : 0)) }))
    const last = msgs.findLast(m => m.kind === 'message')
    const chat: Chat = {
      id, title, automatic_title: opts.auto || opts.direct || undefined, state: 'active', members: ms,
      last, unread, pending: 0, head, last_at: msgs.at(-1)?.at ?? at(9, 0),
      group: group?.id, listed: opts.open ? true : undefined, direct: opts.direct ? true : undefined, agents_paused: true,
    }
    return [chat, msgs]
  }

  const messages: Record<string, Message[]> = {}
  const chats: Chat[] = []
  const elsewhere: Chat[] = []
  const groups: ChatGroup[] = []
  const links: Record<string, Open[]> = {}
  const attention: Record<string, Attention> = {}

  const addChat = (pair: [Chat, Message[]], away = false, mode = 'people') => {
    const [c, ms] = pair
    if (away) elsewhere.push(c); else chats.push(c)
    messages[c.id] = ms
    attention[c.id] = { mode }
  }

  if (many) {
    const gNames = ['Tiny Kart', 'Pocket Synth', 'Comic Reader', 'Tuesday game jam and the level editor everyone asks for', 'Weather Map']
    const cTitles = ['General', 'Sound', 'Track ideas', 'Friday build', 'Menu screens', 'Screenshots', 'Things to try before the next big release']
    gNames.forEach((gName, gi) => {
      const g: ChatGroup = { id: `g-${gi}`, title: gName, state: 'active', members: kartPeople, general: `g${gi}-0`, changed: 1 }
      groups.push(g)
      cTitles.forEach((title, ci) => {
        const unlisted = ci === 2
        const unread = [1, 9, 17, 24].includes(gi * 7 + ci) ? 1 : 0
        addChat(buildChat(`g${gi}-${ci}`, title, g, unlisted ? [sam, lee, kit] : kartPeople, { open: !unlisted, unread }, [
          [lee, 'See you on Friday.', at(9, 1, gi)],
          [robin, 'I’ll have it ready by then.', at(9, Math.max(2, 30 - ci), gi)],
        ]))
      })
      addChat(buildChat(`g${gi}-robin`, 'Robin', g, [sam, robin], { open: false, direct: true }, [
        [robin, 'See you there.', at(8, 10, gi)],
      ]))
    })
    addChat(buildChat('sketchpad', 'Sketchpad app', undefined, [noor, sorrel, sam], { unread: 1 }, [
      [noor, 'Undo works across layers now. Can you try it?', at(9, 12)],
    ]))
    addChat(buildChat('mika', 'Mika', undefined, [mika, sam], {}, [
      [mika, 'I pushed the new title screen.', at(8, 55)],
    ]))
    addChat(buildChat('robot', 'Robot arm model', undefined, [lee, mika, sam], {}, [
      [lee, 'Should the gripper have two fingers or three?', at(14, 20, 1)],
    ]))
    return { groups, chats, elsewhere, messages, links, attention, mine, account, devices, email, invitations, seq: 1 }
  }
  if (kind === 'asked-first') {
    return { groups: [], chats: [], elsewhere: [], messages: {}, links: {}, attention: {}, mine: [], account, devices, email, invitations, seq: 1 }
  }

  const kartGroup: ChatGroup = { id: 'g-kart', title: 'Tiny Kart', state: 'active', members: kartPeople, general: 'kart', changed: 1 }
  const synthGroup: ChatGroup = { id: 'g-synth', title: 'Pocket Synth', state: 'active', members: synthPeople, general: 'synth', changed: 1 }
  groups.push(kartGroup, synthGroup)

  const kartTalk: Message[] = [
    { id: 'k1', chat: 'kart', pos: 1, at: at(9, 38), kind: 'message', from: authorOf(robin), text: 'The kart slides wide on the last corner. Can we fix that before Friday’s build?', in_chat: true, replies: { count: 2, last_at: at(9, 48), from: [authorOf(finch), authorOf(lee)] } },
    { id: 'k2', chat: 'kart', pos: 2, at: at(9, 41), kind: 'message', from: authorOf(wren), text: 'Here’s the tuning in the current build.\n```\nkart = {\n    "top_speed": 28,\n    "drift_grip": 0.55,\n}\n```', in_chat: true },
    { id: 'k4', chat: 'kart', pos: 4, at: at(9, 46), kind: 'message', from: authorOf(finch), text: 'I replayed 200 laps against each idea. At full speed the kart needs 9\u00a0m to turn and the corner gives it 7\u00a0m, which is why braking late never works.\n\n1. **Slow the kart down.** Simple, but the long straight feels dull.\n2. **Raise the drift grip to 0.7.** Same speed and 94% clean laps. It needs new skid marks.\n3. **Widen the corner.** Easier for new players, though we lose the shortcut.\n\nI’d go with the second. We can still change our minds about the corner after Friday.', in_chat: true },
    { id: 'k5', chat: 'kart', pos: 5, at: at(9, 47), kind: 'message', from: authorOf(kit), text: 'Agreed. Build 48 passed with 0.7, and it holds 60 frames a second.', in_chat: true },
    { id: 'k8', chat: 'kart', pos: 8, at: at(9, 49), kind: 'message', from: authorOf(sam), text: 'Second one it is. @Wren, can you update the tuning?', in_chat: true, mentions: [authorOf(wren)], seen_by_refs: [{ seat: wren.seat, agent: wren.agent }, { seat: robin.seat }, { seat: finch.seat, agent: finch.agent }] },
    { id: 'k9', chat: 'kart', pos: 9, at: at(9, 49), kind: 'opened', text: 'Lee started Trailer', opened: { chat: 'trailer', title: 'Trailer' } },
  ]
  const kartGeneral: Chat = {
    id: 'kart', title: 'General', state: 'active', members: kartPeople.map(m => ({ ...m, read_to: 9 })),
    last: kartTalk[4], unread: 0, pending: 0, head: 9, last_at: at(9, 49), group: kartGroup.id, listed: true, agents_paused: true,
  }
  chats.push(kartGeneral)
  messages['kart'] = kartTalk
  messages['kart/k1'] = [
    kartTalk[0]!,
    { id: 'k3', chat: 'kart', pos: 3, at: at(9, 42), kind: 'message', from: authorOf(lee), text: 'I can widen the corner in Blender tonight.', thread: 'k1', in_chat: false },
    { id: 'k6', chat: 'kart', pos: 6, at: at(9, 48), kind: 'message', from: authorOf(finch), text: 'That would give it 11\u00a0m. Every lap I tried was clean, even without braking.', thread: 'k1', in_chat: false },
  ]
  attention['kart'] = { mode: 'people' }
  links['g-kart'] = [{ id: 'l-1', history: 'now', state: 'open', mine: true, made_by: 'Sam', expires: Date.now() + 14 * 86_400_000 }]

  addChat(buildChat('sound', 'Sound', kartGroup, [sam, robin, lee], { open: true, unread: 2 }, [
    [sam, 'The engine loop is in. It still clicks at the end.', at(9, 5)],
    [robin, 'I can hear it too. It’s the last 20 milliseconds.', at(9, 31)],
    [robin, 'Fixed, and the skid is softer now.', at(9, 40)],
  ]), false, 'mentions')

  addChat(buildChat('tracks', 'Track ideas', kartGroup, [sam, lee, kit], { open: false }, [
    [lee, 'What about a track that runs through the windmill?', at(16, 2, 1)],
    [sam, 'Yes, and the sails are the shortcut.', at(16, 10, 1)],
  ]), false, 'everything')

  addChat(buildChat('friday', 'Friday build', kartGroup, kartPeople, { open: true }, [
    [robin, '@everyone Build 48 goes out on Friday at noon.', at(11, 0, 1), { everyone: true }],
    [finch, 'Everything on the list is done except the menu.', at(11, 4, 1)],
  ]), false, 'mentions')

  addChat(buildChat('menu', 'Menu screens', kartGroup, [sam, wren, kit], { open: true }, [
    [kit, 'The start screen has the new lettering.', at(15, 20, 2)],
  ]), false, 'mentions')

  addChat(buildChat('robin', 'Robin', kartGroup, [sam, robin], { open: false, direct: true, unread: 1 }, [
    [sam, 'Are you coming on Saturday?', at(8, 30)],
    [robin, 'Yes! I’ll bring the controllers.', at(9, 44)],
  ]), false, 'everything')

  addChat(buildChat('synth', 'General', synthGroup, synthPeople, { open: true }, [
    [juniper, 'The knobs turn with one finger now.', at(18, 40, 1)],
  ]), false, 'people')

  addChat(buildChat('presets', 'Presets', synthGroup, synthPeople, { open: true }, [
    [pip, 'Forty presets load in 80 milliseconds. The old way took two seconds.', at(13, 15, 3)],
  ]), false, 'mentions')

  // Unjoined open chats in Tiny Kart
  addChat(buildChat('trailer', 'Trailer', kartGroup, [lee, kit], { open: true }, [
    [lee, 'Thirty seconds, no more. I’d open on the last corner.', at(9, 49)],
    [kit, 'Then the title comes in as the kart lands.', at(9, 50)],
  ]), true)

  addChat(buildChat('music', 'Music', kartGroup, [robin, finch], { open: true }, [
    [robin, 'A banjo for the farm track?', at(10, 0, 4)],
    [finch, 'I found three loops we may use. All of them are 120 beats a minute.', at(10, 2, 4)],
  ]), true)

  // Chats outside any group
  addChat(buildChat('sketchpad', 'Sketchpad app', undefined, [noor, sorrel, sam], { unread: 1 }, [
    [noor, 'Undo works across layers now. Can you try it?', at(9, 12)],
  ]), false, 'people')

  addChat(buildChat('mika', 'Mika', undefined, [mika, sam], {}, [
    [mika, 'I pushed the new title screen.', at(8, 55)],
  ]), false, 'everything')

  if (kind === 'deleted-thread') {
    const k8 = kartTalk.find(m => m.id === 'k8')!
    k8.replies = { count: 1, last_at: at(9, 50), from: [authorOf(robin)] }
    messages['kart/k8'] = [
      k8,
      { id: 'k10', chat: 'kart', pos: 10, at: at(9, 50), kind: 'message', from: authorOf(robin), text: 'The second one, with the bridge.', thread: 'k8', in_chat: false },
    ]
  }
  if (kind === 'agents-absent') {
    const sound = chats.find(c => c.id === 'sound')
    if (sound) sound.members = [sam, scout, robin, lee]
    const general = messages['kart']
    if (general) general.push({ id: 'kart-scout', chat: 'kart', pos: general.length + 1, at: at(9, 50), kind: 'joined', text: 'Scout (Sam’s agent) joined', in_chat: true })
  }

  return { groups, chats, elsewhere, messages, links, attention, mine, account, devices, email, invitations, seq: 1 }
}

let state: State | undefined
const clone = <T>(v: T): T => structuredClone(v)

export function sampleKind(): SampleKind | undefined {
  if (typeof location === 'undefined') return undefined
  const p = new URLSearchParams(location.search).get('sample')
  return p === 'groups' || p === 'many' || p === 'agents-many' || p === 'agents-absent' || p === 'agents-none' || p === 'deleted-thread' || p === 'asked' || p === 'asked-first' || p === 'note' || p === 'invite-account' ? p : undefined
}

function getState(): State {
  if (!state) state = makeSeed(sampleKind() ?? 'groups')
  return state
}

function findChat(s: State, id: string): Chat | undefined {
  return s.chats.find(c => c.id === id) ?? s.elsewhere.find(c => c.id === id)
}
function findGroup(s: State, id: string): ChatGroup | undefined {
  return s.groups.find(g => g.id === id)
}
function nextID(s: State, prefix: string) { return `${prefix}-${++s.seq}` }
function touch(c: Chat) { c.changed = (c.changed ?? 0) + 1 }
function touchGroup(g: ChatGroup) { g.changed = (g.changed ?? 0) + 1 }

/** Handles `hilltop` CLI commands against made-up Phase 2 JSON. */
export function runSample(args: string[], input = ''): unknown {
  const s = getState()
  const cmd = args[0]
  const pos: string[] = []
  const flags: Record<string, string[]> = {}
  let rest = false
  for (let i = 1; i < args.length; i++) {
    const a = args[i]!
    if (!rest && a === '--') { rest = true; continue }
    if (!rest && a.startsWith('--')) {
      const eq = a.indexOf('=')
      if (eq > 0) (flags[a.slice(2, eq)] ??= []).push(a.slice(eq + 1))
      else if (['local', 'unlisted', 'remove', 'also-to-chat', 'by-use', 'from-json', 'unsnooze'].includes(a.slice(2))) (flags[a.slice(2)] ??= []).push('true')
      else (flags[a.slice(2)] ??= []).push(args[++i] ?? 'true')
    } else pos.push(a)
  }

  switch (cmd) {
    case 'name': return { name: 'Sam', icon: 'bird-9' }
    case 'account': {
      if (pos[0] === 'invitations') {
        s.account.open_to_invitations = pos[1] === 'on'
        s.account.ask_invitations = undefined
      }
      return clone(s.account)
    }
    case 'devices': return { devices: clone(s.devices) }
    case 'email': return clone(s.email)
    case 'invitations': return clone(s.invitations)
    case 'accept': {
      const id = pos[0]!, i = s.invitations.findIndex(o => o.id === id)
      if (i < 0) throw new SampleError('no_invitation', 'This invitation is no longer available.')
      const inv = s.invitations.splice(i, 1)[0]!
      const cid = nextID(s, 'c'), gid = 'g' + cid
      const sam = person('s-sam', pos[1] || 'Sam', 'bird-9', { mine: true })
      const inviter = person('s-inv', inv.from || 'Juniper', 'bird-3')
      const title = inv.group_title?.trim() || 'A chat'
      const g: ChatGroup = { id: gid, title, state: 'active', members: [inviter, sam], general: cid, chats: [cid], changed: 1 }
      const c: Chat = { id: cid, title: 'General', state: 'active', members: [inviter, sam], unread: 0, pending: 0, head: 0, last_at: Date.now(), group: gid, group_title: title, listed: true, agents_paused: true, changed: 1 }
      s.groups.push(g); s.chats.push(c); s.messages[cid] = []; s.attention[cid] = { mode: 'people' }
      return clone(c)
    }
    case 'ignore': {
      s.invitations = s.invitations.filter(o => o.id !== pos[0])
      return { ignored: true }
    }
    case 'agents': return clone(s.mine)
    case 'bring': {
      const c = findChat(s, pos[0]!), agentName = pos[1]!
      if (!c) throw new SampleError('no_chat', 'There is no chat by that name.')
      const info = s.mine.find(a => a.name.toLowerCase() === agentName.toLowerCase())
      if (!info) throw new SampleError('no_agent', `There is no agent called ${agentName}.`)
      const me = c.members.find(isMe) ?? person('s-sam', 'Sam', 'bird-9', { mine: true })
      const here: Member = {
        seat: me.seat, agent: info.name, name: info.name, label: `${info.name} (${me.name}’s agent)`,
        icon: info.icon, kind: 'agent', owner: me.name, mine: true, state: 'in', read_to: c.head,
        device_name: info.here ? undefined : info.device, waiting: info.here ? undefined : true,
      }
      const g = c.group ? findGroup(s, c.group) : undefined
      if (g && !g.members.some(m => idOf(m) === idOf(here))) { g.members.push(here); touchGroup(g) }
      if (!c.members.some(m => idOf(m) === idOf(here))) {
        c.members.push(here)
        ;(s.messages[c.id] ??= []).push({ id: nextID(s, 'e'), chat: c.id, pos: ++c.head, at: Date.now(), kind: 'joined', text: `${here.label} joined`, in_chat: true })
      }
      touch(c)
      return clone(c)
    }
    case 'delete': {
      const id = pos[0]!, mid = pos[1]!
      let deleted: Message | undefined
      for (const key of Object.keys(s.messages)) {
        if (key !== id && !key.startsWith(id + '/')) continue
        const list = s.messages[key]!
        const k = list.findIndex(m => m.id === mid)
        if (k >= 0) {
          const after = withoutWords(list[k]!)
          deleted = after
          if (isGone(after)) list.splice(k, 1); else list[k] = after
        }
        for (const o of list) if (o.reply_to?.id === mid) o.reply_to.excerpt = 'Message deleted'
      }
      if (!deleted) throw new SampleError('no_message', 'No message here has that ID.')
      const c = findChat(s, id)
      if (c && c.last?.id === mid) c.last = (s.messages[id] ?? []).findLast(m => m.kind === 'message' && !m.deleted)
      if (c) touch(c)
      return clone(deleted)
    }
    case 'groups': return clone(s.groups)
    case 'chats': return clone(s.chats)
    case 'messages': {
      const id = pos[0]!, thread = flags.thread?.[0]
      const list = s.messages[thread ? `${id}/${thread}` : id] ?? (thread ? [s.messages[id]?.find(m => m.id === thread)].filter(Boolean) as Message[] : [])
      return clone(list)
    }
    case 'threads': return []
    case 'shared': return { items: [], kinds: [] }
    case 'links': return clone(s.links[pos[0]!] ?? [])
    case 'wake': {
      const id = pos[0]!, cur = s.attention[id] ?? { mode: 'people' }
      if (flags.unsnooze) delete cur.snooze_until
      else if (flags.until?.[0]) cur.snooze_until = Date.parse(flags.until[0])
      else if (pos[1]) { cur.mode = pos[1]; delete cur.snooze_until }
      s.attention[id] = cur
      return clone(cur)
    }
    case 'browse': {
      const gid = pos[0]!
      const all: OpenChat[] = [...s.chats, ...s.elsewhere].filter(c => c.group === gid && c.listed).map(c => ({
        id: c.id, title: c.title, members: c.members.map(authorOf), count: c.members.length, last_at: c.last_at,
        joined: s.chats.some(o => o.id === c.id) || undefined,
      }))
      return clone(all)
    }
    case 'enter': {
      const id = pos[0]!, idx = s.elsewhere.findIndex(c => c.id === id)
      if (idx < 0) {
        const existing = s.chats.find(c => c.id === id)
        if (!existing) throw new SampleError('no_chat', 'There is no chat by that name.')
        return clone(existing)
      }
      const c = s.elsewhere.splice(idx, 1)[0]!
      const g = findGroup(s, c.group!)
      const me = g?.members.find(isMe)
      c.state = 'active'; c.note = undefined
      if (me && !c.members.some(isMe)) c.members.push({ ...me, read_to: c.head })
      c.head++; c.last_at = Date.now(); touch(c)
      const joined: Message = { id: nextID(s, 'm'), chat: c.id, pos: c.head, at: c.last_at, kind: 'joined', text: `${me?.name ?? 'Sam'} joined` }
      ;(s.messages[c.id] ??= []).push(joined)
      s.chats.push(c)
      s.attention[c.id] ??= { mode: 'mentions' }
      return clone(c)
    }
    case 'start': {
      const place = flags.in?.[0], groupTitle = flags['group-title']?.[0] ?? '', unlisted = !!flags.unlisted, withNames = flags.with ?? []
      const title = pos[0]?.trim() ?? ''
      if (!place) {
        const id = nextID(s, 'c'), me = person('s-sam', flags.name?.[0] || 'Sam', flags.icon?.[0] || 'bird-9', { mine: true })
        const c: Chat = { id, title: title || 'New chat', automatic_title: !title || undefined, state: 'active', members: [me], unread: 0, pending: 0, head: 1, last_at: Date.now(), agents_paused: true, changed: 1 }
        s.chats.push(c); s.messages[id] = [{ id: nextID(s, 'm'), chat: id, pos: 1, at: c.last_at!, kind: 'joined', text: `${me.name} started the chat` }]
        return clone(c)
      }
      // If `place` is a lone chat, promote it to a group first.
      const lone = s.chats.find(c => c.id === place && !c.group)
      if (lone) {
        const g: ChatGroup = { id: 'g-' + lone.id, title: groupTitle || lone.title, state: 'active', members: lone.members.map(m => ({ ...m })), general: lone.id, changed: 1 }
        s.groups.push(g)
        lone.group = g.id; lone.listed = true; lone.title = 'General'; lone.automatic_title = undefined; touch(lone)
      }
      const g = findGroup(s, s.chats.find(c => c.id === place)?.group ?? place)
      if (!g) throw new SampleError('no_chat', 'There is no group by that name.')
      const me = g.members.find(isMe)!
      const picked = withNames.map(w => g.members.find(m => m.name.toLowerCase() === w.toLowerCase() || (m.agent ? `${m.seat}:${m.agent}` : m.seat) === w)).filter((m): m is Member => !!m)
      const isDirect = unlisted && !title && picked.length === 1 && picked[0]!.kind === 'person'
      if (isDirect) {
        const existing = s.chats.find(c => c.group === g.id && c.direct && c.state === 'active' && c.members.some(m => m.seat === picked[0]!.seat))
        if (existing) return clone(existing)
      }
      const name = title || list(picked.map(m => m.name))
      const id = nextID(s, 'c'), now = Date.now()
      const c: Chat = {
        id, title: name, automatic_title: !title || undefined, state: 'active',
        members: [me, ...picked].map(m => ({ ...m, read_to: 1 })), unread: 0, pending: 0, head: 1, last_at: now,
        group: g.id, listed: !unlisted || undefined, direct: isDirect || undefined, agents_paused: true, changed: 1,
      }
      s.chats.push(c)
      s.messages[id] = [{ id: nextID(s, 'm'), chat: id, pos: 1, at: now, kind: 'joined', text: `${me.name} started the chat` }]
      s.attention[id] = { mode: unlisted ? 'everything' : 'mentions' }
      if (!unlisted && g.general) {
        const gen = findChat(s, g.general)
        if (gen) {
          gen.head++; gen.last_at = now; touch(gen)
          ;(s.messages[gen.id] ??= []).push({ id: nextID(s, 'm'), chat: gen.id, pos: gen.head, at: now, kind: 'opened', text: `${me.name} started ${name}`, opened: { chat: id, title: name } })
        }
      }
      return clone(c)
    }
    case 'add': {
      const id = pos[0]!, who = pos.slice(1), c = s.chats.find(o => o.id === id)
      if (!c) throw new SampleError('no_chat', 'There is no chat by that name.')
      const g = c.group ? findGroup(s, c.group) : undefined, me = c.members.find(isMe)!
      for (const w of who) {
        const m = g?.members.find(o => o.name.toLowerCase() === w.toLowerCase() || (o.agent ? `${o.seat}:${o.agent}` : o.seat) === w)
        if (!m || c.members.some(o => idOf(o) === idOf(m))) continue
        c.members.push({ ...m, read_to: 0 })
        c.head++; c.last_at = Date.now()
        ;(s.messages[c.id] ??= []).push({ id: nextID(s, 'm'), chat: c.id, pos: c.head, at: c.last_at, kind: 'added', text: `${me.name} added ${m.name}` })
      }
      c.direct = undefined; touch(c)
      return clone(c)
    }
    case 'send': {
      const id = pos[0]!, text = input, thread = flags.reply?.[0], also = !!flags['also-to-chat'], c = findChat(s, id)
      if (!c) throw new SampleError('no_chat', 'There is no chat by that name.')
      const me = c.members.find(isMe)!, now = Date.now()
      c.head++; c.last_at = now; touch(c)
      const m: Message = {
        id: flags.id?.[0] ?? nextID(s, 'm'), chat: id, pos: c.head, at: now, kind: 'message', from: authorOf(me), text,
        thread, in_chat: !thread || also, everyone: /(?:^|[^\p{L}\p{N}_])@everyone(?![\p{L}\p{N}_/])/iu.test(text) || undefined,
      }
      if (!thread || also) (s.messages[id] ??= []).push(m)
      if (thread) (s.messages[`${id}/${thread}`] ??= []).push(m)
      c.last = m
      return clone(m)
    }
    case 'edit': {
      const id = pos[0]!, mid = pos[1]!, text = input
      for (const key of Object.keys(s.messages)) {
        if (key !== id && !key.startsWith(id + '/')) continue
        const found = s.messages[key]!.find(m => m.id === mid)
        if (found) { found.text = text; found.edited = true; return clone(found) }
      }
      throw new SampleError('no_message', 'No message here has that ID.')
    }
    case 'pause': case 'resume': {
      const c = findChat(s, pos[0]!)
      if (!c) throw new SampleError('no_chat', 'There is no chat by that name.')
      c.agents_paused = cmd === 'pause' ? true : undefined; touch(c)
      return clone(c)
    }
    case 'read': case 'unread': {
      const c = findChat(s, pos[0]!)
      if (!c) throw new SampleError('no_chat', 'There is no chat by that name.')
      if (cmd === 'read') { c.unread = 0; c.marked_unread = undefined; const me = c.members.find(isMe); if (me) me.read_to = c.head }
      else c.marked_unread = true
      touch(c)
      return clone(c)
    }
    case 'pin': case 'unpin': {
      const g = findGroup(s, pos[0]!)
      if (g) { g.pinned_at = cmd === 'pin' ? Date.now() : undefined; touchGroup(g); return clone(g) }
      const c = findChat(s, pos[0]!)
      if (!c) throw new SampleError('no_chat', 'There is no chat by that name.')
      c.pinned_at = cmd === 'pin' ? Date.now() : undefined; touch(c)
      return clone(c)
    }
    case 'rename': {
      const g = findGroup(s, pos[0]!), title = pos[1] ?? ''
      if (g) { g.title = title; touchGroup(g); return clone(g) }
      const c = findChat(s, pos[0]!)
      if (!c) throw new SampleError('no_chat', 'There is no chat by that name.')
      c.title = title; c.automatic_title = undefined; touch(c)
      return clone(c)
    }
    case 'icon': {
      const g = findGroup(s, pos[0]!), icon = pos[1] ?? ''
      if (g) {
        for (const m of g.members) if (isMe(m)) m.icon = icon
        for (const c of s.chats) if (c.group === g.id) { for (const m of c.members) if (isMe(m)) m.icon = icon; touch(c) }
        touchGroup(g); return clone(g)
      }
      const c = findChat(s, pos[0]!)
      if (c) { for (const m of c.members) if (isMe(m)) m.icon = icon; touch(c); return clone(c) }
      return {}
    }
    case 'leave': {
      const g = findGroup(s, pos[0]!)
      if (g) {
        g.state = 'left'; g.note = 'You left this group.'; touchGroup(g)
        for (const c of s.chats) if (c.group === g.id) { c.state = 'left'; c.note = g.note; touch(c) }
        return clone(g)
      }
      const c = findChat(s, pos[0]!)
      if (!c) throw new SampleError('no_chat', 'There is no chat by that name.')
      c.state = 'left'; c.note = 'You left this chat.'; touch(c)
      return clone(c)
    }
    case 'remove': case 'dismiss': {
      const g = findGroup(s, pos[0]!)
      if (g) {
        const seat = pos[1]!
        g.members = g.members.filter(m => m.seat !== seat); touchGroup(g)
        for (const c of s.chats) if (c.group === g.id) { c.members = c.members.filter(m => m.seat !== seat); touch(c) }
        return clone(g)
      }
      const c = findChat(s, pos[0]!)
      if (!c) throw new SampleError('no_chat', 'There is no chat by that name.')
      if (cmd === 'dismiss') c.members = c.members.filter(m => !(m.mine && m.agent === flags.agent?.[0]))
      else c.members = c.members.filter(m => m.seat !== pos[1])
      touch(c)
      return clone(c)
    }
    case 'forget': {
      const gi = s.groups.findIndex(g => g.id === pos[0])
      if (gi >= 0) {
        const gid = s.groups[gi]!.id
        s.groups.splice(gi, 1)
        s.chats = s.chats.filter(c => c.group !== gid)
        s.elsewhere = s.elsewhere.filter(c => c.group !== gid)
        return {}
      }
      s.chats = s.chats.filter(c => c.id !== pos[0])
      return {}
    }
    case 'invite': {
      const id = pos[0]!, linkID = nextID(s, 'l'), username = flags.username?.[0]
      if (username !== undefined) {
        if (username.toLowerCase() === 'nobody') throw new SampleError('no_user', `Hilltop couldn’t invite @${username}. They may not have an account or may not be open to invitations.`)
        const target = findChat(s, id)?.group ?? id
        ;(s.links[target] ??= []).push({ id: linkID, history: flags.history?.[0] ?? 'now', state: 'open', mine: true, made_by: 'Sam', for_username: username, expires: Date.now() + 14 * 86_400_000 })
        return { username, state: 'sent' }
      }
      const target = findChat(s, id)?.group ?? id
      ;(s.links[target] ??= []).push({ id: linkID, history: flags.history?.[0] ?? 'now', state: 'open', mine: true, made_by: 'Sam', expires: Date.now() + 14 * 86_400_000 })
      return { id: linkID, url: `https://hilltop.example/join#${'a'.repeat(43)}` }
    }
    case 'revoke': {
      const id = pos[0]!, lid = pos[1]!
      if (s.links[id]) s.links[id] = s.links[id]!.filter(l => l.id !== lid)
      return {}
    }
    case 'prompt': return { prompt: 'Join this Hilltop chat with `hilltop join`.' }
    case 'search': {
      const q = input.trim().toLowerCase()
      const found = Object.values(s.messages).flat().filter(m => m.kind === 'message' && m.from && m.text.toLowerCase().includes(q)).slice(0, 20).map(m => ({
        id: m.id, chat: m.chat, pos: m.pos, at: m.at, from: m.from!, in_chat: m.in_chat !== false, thread: m.thread,
        words: [{ text: m.text, match: false }],
      }))
      return { messages: clone(found), more: false }
    }
    default: return {}
  }
}
