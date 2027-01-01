import { isGone, isMe, withoutWords } from './chats'
import type { Account, Device, Email } from './devices'
import { idOf } from './icons'
import type { Announcement, Answer, Attachment, Attention, Author, Chat, ChatGroup, Member, Message, MyAgent, Open, OpenChat, PersonalInvitation, Question, Said } from './types'

// Compact sample states for inspecting screens in dev (?sample=groups, one, none, many, agents-many, agents-absent, deleted-thread, questions, asked, asked-first, note, invite-account).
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

export type SampleKind = 'groups' | 'one' | 'none' | 'many' | 'agents-many' | 'agents-absent' | 'agents-none' | 'deleted-thread' | 'questions' | 'asked' | 'asked-first' | 'note' | 'invite-account'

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

  robin.status = '🏎️ Tuning the last turn'
  robin.joined_at = at(11, 20, 63)
  sam.joined_at = at(11, 20, 42)
  const kartPeople = kind === 'agents-absent' ? [sam, wren, scout, robin, finch, lee, kit] : [sam, wren, robin, finch, lee, kit]
  const messages: Record<string, Message[]> = {}, chats: Chat[] = [], elsewhere: Chat[] = [], groups: ChatGroup[] = [], links: Record<string, Open[]> = {}, attention: Record<string, Attention> = {}
  const add = (id: string, title: string, group: ChatGroup | undefined, members: Member[], opts: { open?: boolean; direct?: boolean; unnamed?: boolean; unread?: number; away?: boolean; mode?: string }, said: [Member, string, number, Partial<Message>?][]) => {
    const ms: Message[] = said.map(([who, text, time, extra], i) => ({ id: `${id}-${i + 1}`, chat: id, pos: i + 1, at: time, kind: 'message', from: authorOf(who), text, in_chat: true, ...extra }))
    const unread = opts.unread ?? 0, head = ms.length
    const c: Chat = { id, title, state: 'active', members: members.map(m => ({ ...m, read_to: Math.max(0, head - (isMe(m) ? unread : 0)) })), last: ms.at(-1), unread, pending: 0, head, last_at: ms.at(-1)?.at ?? at(9, 0), group: group?.id, listed: opts.open ? true : undefined, direct: opts.direct ? true : undefined, automatic_title: opts.unnamed || opts.direct || undefined, since: chats.length, agents_paused: true }
    if (group && opts.open && opts.away) group.joinable = (group.joinable ?? 0) + 1
    ;(opts.away ? elsewhere : chats).push(c); messages[id] = ms; attention[id] = { mode: opts.mode ?? 'people' }
  }

  /** A question in each state there is, and announcements, one to a chat. */
  function addQuestions() {
    const mina = person('s-mina', 'Mina', 'bird-7'), all = [sam, wren, robin, finch, mina], by = (...m: Member[]) => m.map(authorOf)
    const file = (id: string, placed = true, more: Partial<Attachment> = {}): Attachment => { const [, name, w, h] = id.match(/^(\w+)-(\d+)x(\d+)/)!; return { id, name: name + '.png', type: 'image/png', size: 48_000, picture: true, width: +w!, height: +h!, placed, ...more } }
    const looks = () => [file('painterly-800x500'), file('pixel-800x500'), file('flat-800x500')]
    const look = (more: Partial<Question> = {}, chosen: Member[][] = [[], [], []]): Question => ({
      title: 'Which look for the start screen?', body: 'All three run at 60 fps on an old phone. **Painterly** needs about a week more of drawing.', for: by(sam, robin, finch), asked: 3, answered: chosen.flat().length, otherwise: 'I start on Painterly.',
      choices: [{ text: 'Painterly', suggested: true, file: 'painterly-800x500', by: by(...chosen[0]!) }, { text: 'Pixel', about: 'Quickest to finish', file: 'pixel-800x500', by: by(...chosen[1]!) }, { text: 'Flat', about: 'Easiest to animate', file: 'flat-800x500', by: by(...chosen[2]!) }], ...more,
    })
    const answer = (m: Member, choices?: number[], text?: string): Answer => ({ from: authorOf(m), choices, text, at: at(10, 50) })
    const three = (more: Partial<Question> = {}, chosen: Member[][] = [[], [], [], []], several = false): Question => ({
      title: 'Three things before Friday’s build', asked: 1, answered: 0, for: by(sam), otherwise: 'I start on Painterly and leave the files.',
      questions: [
        { title: 'Which look for the start screen?', choices: [{ text: 'Painterly', suggested: true, file: 'painterly-800x500', by: by(...chosen[0]!) }, { text: 'Pixel', about: 'Quickest to finish', file: 'pixel-800x500', by: by(...chosen[1]!) }, { text: 'Flat', about: 'Easiest to animate', file: 'flat-800x500' }] },
        { title: several ? 'Which tracks go in it?' : 'Can I move the save files?', several: several || undefined, body: several ? undefined : 'Old saves come along.', choices: several ? [{ text: 'Harbor', by: by(...chosen[2]!) }, { text: 'Old Town', by: by(...chosen[3]!) }, { text: 'Night Pass', about: 'The lights still flicker' }] : [{ text: 'Move them', suggested: true, by: by(...chosen[2]!) }, { text: 'Keep them where they are', by: by(...chosen[3]!) }] },
        { title: 'What is the last corner called?' },
      ], ...more,
    })
    const all3 = (m: Member, each: Said[], text?: string): Answer => ({ from: authorOf(m), each, text, at: at(10, 50) })
    const ask = (id: string, title: string, q: Question, files?: Attachment[], more: Partial<Message> = {}, unread = 0, who = wren) => {
      add(id, title, undefined, all, { unread }, [[robin, 'The new build is up.', at(10, 30)], [who, `**${q.title}**`, at(10, 42), { question: q, files, ...more }]])
      if (q.waiting) chats.at(-1)!.asks = { message: `${id}-2`, title: q.title, from: authorOf(who), count: 1 }
    }
    const tell = (id: string, title: string, a: Announcement, files?: Attachment[], more: Partial<Message> = {}) => add(id, title, undefined, all, {}, [[robin, 'The new build is up.', at(10, 30)], [wren, `**${a.title}**`, at(16, 5), { announcement: a, files, ...more }]])
    const night = { title: 'Tiny Kart 0.4 is out', body: 'Night races are here, and the last corner no longer slides.\n\n- **Three new tracks**, all after dark\n- Your saves moved along\n- Controllers work in the menu', button: { text: 'See What’s New', url: 'https://tinykart.example/0.4', host: 'tinykart.example' } }
    ask('look', 'Tiny Kart', look({ waiting: true }), looks(), {}, 1)
    ask('answered', 'Answered', look({ answers: [answer(robin, [1]), answer(finch, [3]), answer(sam, [1], 'With bolder shapes, please.')], mine: answer(sam, [1], 'With bolder shapes, please.') }, [[robin, sam], [], [finch]]), looks())
    ask('decided', 'Decided', look({ answers: [answer(robin, [1]), answer(sam, [1]), answer(finch, [3])], closed: { by: authorOf(wren), choices: [1], text: 'The bold shapes go on the menu.', at: at(11, 0) } }, [[robin, sam], [], [finch]]), looks())
    ask('saves', 'Without pictures', { title: 'Can I move the save files?', body: 'They would go from `~/kart` to `~/.local/share/kart`. Old saves come along.', asked: 1, answered: 0, for: by(sam), waiting: true, can_close: true, choices: [{ text: 'Move them', suggested: true }, { text: 'Keep them where they are' }] })
    ask('tracks', 'Several', { title: 'Which tracks go in the first test?', several: true, asked: 2, answered: 1, for: by(sam, robin), waiting: true, answers: [answer(robin, [1, 3])], choices: [{ text: 'Harbor', about: 'Finished', by: by(robin) }, { text: 'Old Town', about: 'Finished' }, { text: 'Night Pass', about: 'The lights still flicker', by: by(robin) }] })
    ask('words', 'In your own words', { title: 'What should the last corner be called?', body: 'It’s the tight one by the lighthouse. The name goes on the sign.', asked: 3, answered: 1, waiting: true, answers: [answer(robin, undefined, 'Keeper’s Bend')] })
    ask('dropped', 'Closed with words', { title: 'Can I move the save files?', asked: 2, answered: 1, answers: [answer(robin, [2])], closed: { by: authorOf(wren), text: 'Robin moved them already, so this isn’t needed any more.', at: at(11, 0) }, choices: [{ text: 'Move them', suggested: true }, { text: 'Keep them where they are', by: by(robin) }] })
    ask('several-pictures', 'Several with pictures', look({ several: true, waiting: true, for: undefined }, [[robin], [robin], []]), looks())
    ask('yours', 'Asked by you', { ...look({ can_close: true, for: by(robin, finch), asked: 2, answers: [answer(robin, [2])] }, [[], [robin], []]) }, looks(), {}, 0, sam)
    const long = 'I would keep the old colors, because people know the kart by them, and change only the outlines.\n\n1. The body stays `#e2553f`\n2. The wheels get a lighter rim\n3. The driver’s scarf follows the wind\n\nWe tried the darker red in spring and nobody could find the kart on the night track. The lighter rim does more for that than any color.\n\nIf there is time, the menu could have the same outlines.'
    ask('much', 'Far too much', { title: 'How should the kart handle when it leaves the road, now that the grass, the sand and the water all slow it down by a different amount?', body: 'Before and after:\n\n![Before](file:pixel-800x500) ![After](file:painterly-800x500)\n\n| Ground | Now | Then |\n|---|---:|---:|\n| Grass | 40% | 60% |\n| Sand | 20% | 45% |\n\n```lua\nif ground.kind == "sand" then\n    kart.speed = kart.speed * 0.45\nend\n```\n\nThe menu on a phone:\n\n![The menu on a phone](file:menu-390x844)\n\nThe whole lap is in ![One lap](file:lap-1x1).', asked: 12, answered: 9, waiting: true, for: by(sam, robin, finch, mina, lee, kit, juniper, noor, mika), otherwise: 'I keep it as it is.', can_close: true,
      answers: [answer(robin, [1], long), answer(finch, [1]), answer(mina, [1], 'Yes'), answer(lee, [1])],
      choices: [{ text: 'Slow it down by the **same amount** everywhere, so that leaving the road costs the same on every track and nobody has to learn three kinds of ground', about: 'One line in `ground.lua`. See https://github.com/tinykart/kart/pull/31.', suggested: true, by: by(robin, finch, mina, lee, kit) }, { text: 'Keep three amounts', about: 'As it is now.\n\nThe sand on Harbor would need a sign.' }, { text: 'Neither' }] },
      [file('pixel-800x500'), file('painterly-800x500'), file('menu-390x844'), file('lap-1x1', true, { name: 'one-lap.mp4', type: 'video/mp4', picture: undefined, width: undefined, height: undefined, size: 8_400_000 }), file('flat-800x500', false)])
    ask('phones', 'Tall pictures', { title: 'Which menu?', asked: 5, answered: 0, waiting: true, choices: [{ text: 'With the kart on top', file: 'menu-390x844' }, { text: 'With the track behind it, and the name in the corner', file: 'painterly-390x844', about: 'Two days more' }, { text: 'Only words', file: 'flat-390x844' }, { text: 'As it is', file: 'pixel-390x844' }] }, [file('menu-390x844'), file('painterly-390x844'), file('flat-390x844'), file('pixel-390x844')])
    // Several on one card.
    ask('three', 'Three questions', three({ waiting: true }), looks())
    const robins = all3(robin, [{ question: 1, choices: [2] }, { question: 2, choices: [1, 2], text: 'Old Town only if the lamps are done.' }, { question: 3, text: 'Keeper’s Bend' }]), sams = all3(sam, [{ question: 1, choices: [1], text: 'With bolder shapes, please.' }, { question: 2, choices: [1] }], 'All of it by Thursday, if you can.')
    ask('three-yours', 'Three, asked by you', three({ can_close: true, asked: 2, answered: 1, for: by(robin, finch), answers: [robins] }, [[], [robin], [robin], [robin]], true), looks(), {}, 0, sam)
    ask('three-answered', 'Three, answered', three({ asked: 2, answered: 2, for: by(sam, robin), answers: [robins, sams], mine: sams }, [[sam], [robin], [robin, sam], [robin]], true), looks())
    ask('three-closed', 'Three, closed', three({ asked: 2, answered: 1, for: by(sam, robin), answers: [robins], closed: { by: authorOf(wren), each: [{ question: 1, choices: [1] }, { question: 2, choices: [1, 2] }, { question: 3, text: 'It’s **Keeper’s Bend**.' }], text: 'All of it goes in tonight’s build.', at: at(11, 0) } }, [[], [robin], [robin], [robin]], true), looks())
    // Announcements.
    tell('news', 'Announcement', { ...night, picture: 'painterly-1200x720' }, [file('painterly-1200x720')], { reactions: [{ emoji: '🎉', by: by(robin, mina, sam), mine: true }, { emoji: '🏁', by: by(robin) }], replies: { count: 2, last_at: at(16, 20), from: by(robin) } })
    tell('news-plain', 'Without a picture', { title: 'The server moves on Saturday', body: 'From **10 to 11** in the morning nobody can race online. Everything else keeps working.', button: { text: 'Read the Plan', url: 'https://tinykart.example/plan', host: 'tinykart.example' } })
    tell('news-tall', 'With far too much', { title: 'Tiny Kart is on every phone, every tablet and the two old computers in the workshop, and all of them can race each other', picture: 'menu-390x844', body: long + '\n\n```lua\nkart.speed = 40\n```', button: { text: 'Read everything that is new in 0.4 today', url: 'https://a.very.long.name.for.a.site.that.goes.on.and.on.tinykart.example/0.4', host: 'a.very.long.name.for.a.site.that.goes.on.and.on.tinykart.example' } }, [file('menu-390x844')])
  }
  if (kind === 'asked-first') return { groups, chats, elsewhere, messages, links, attention, mine: [], account, devices, email, invitations, seq: 1 }

  if (kind === 'questions') {
    addQuestions()
    return { groups, chats, elsewhere, messages, links, attention, mine, account, devices, email, invitations, seq: 1 }
  }

  if (kind === 'many') {
    const gNames = ['Tiny Kart', 'Pocket Synth', 'Comic Reader', 'Tuesday game jam and the level editor everyone asks for', 'Weather Map']
    const cTitles = ['General', 'Sound', 'Track ideas', 'Friday build', 'Menu screens', 'Screenshots']
    gNames.forEach((gName, gi) => {
      const g: ChatGroup = { id: `g-${gi}`, title: gName, state: 'active', members: kartPeople, general: `g${gi}-0`, changed: 1, since: gi }
      groups.push(g)
      cTitles.forEach((title, ci) => add(`g${gi}-${ci}`, title, g, ci === 2 ? [sam, lee, kit] : kartPeople, { open: ci !== 2, unread: ci === 1 && gi < 2 ? 1 : 0 }, [[lee, 'See you on Friday.', at(9, 10, gi)]]))
      add(`g${gi}-robin`, 'Robin', g, [sam, robin], { direct: true }, [[robin, 'See you there.', at(8, 10, gi)]])
    })
    add('mika', 'Mika', undefined, [mika, sam], { unnamed: true }, [[mika, 'I pushed the new title screen.', at(8, 55)]])
    return { groups, chats, elsewhere, messages, links, attention, mine, account, devices, email, invitations, seq: 1 }
  }

  // Before there is any group, and with one that is a single chat.
  if (kind === 'none' || kind === 'one') {
    add('mika', 'Mika', undefined, [mika, sam], { unnamed: true }, [[mika, 'I pushed the new title screen.', at(8, 55)]])
    if (kind === 'one') add('sketchpad', 'Sketchpad app', undefined, [noor, sam, wren], { unread: 1 }, [[noor, 'Undo works across layers now.', at(9, 12)]])
    return { groups, chats, elsewhere, messages, links, attention, mine, account, devices, email, invitations, seq: 1 }
  }

  const kart: ChatGroup = { id: 'g-kart', title: 'Tiny Kart', state: 'active', members: kartPeople, general: 'kart', changed: 1, since: 1 }
  const synth: ChatGroup = { id: 'g-synth', title: 'Pocket Synth', state: 'active', members: [juniper, pip, sam], general: 'synth', changed: 1, since: 2 }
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
  links['g-kart'] = [{ id: 'l-2', history: 'now', state: 'open', mine: true, made_by: 'Sam', for_person: { name: 'Mika', contact: mika.contact!, icon: mika.icon } }, { id: 'l-1', history: 'now', state: 'open', mine: true, made_by: 'Sam', expires: Date.now() + 14 * 86_400_000 }]

  add('sound', 'Sound', kart, kind === 'agents-absent' ? [sam, scout, robin, lee] : [sam, robin, lee], { open: true, unread: 2, mode: 'mentions' }, [[sam, 'The engine loop is in.', at(9, 5)], [robin, 'Fixed, and the skid is softer now.', at(9, 40)]])
  add('tracks', 'Track ideas', kart, [sam, lee, kit], { mode: 'everything' }, [[lee, 'What about a track through the windmill?', at(16, 2, 1)]])
  add('robin', 'Robin', kart, [sam, robin], { direct: true, unread: 1, mode: 'everything' }, [[robin, 'Yes! I’ll bring the controllers.', at(9, 44)]])
  add('synth', 'General', synth, [juniper, pip, sam], { open: true }, [[juniper, 'The knobs turn with one finger now.', at(18, 40, 1)]])
  add('trailer', 'Trailer', kart, [lee, kit], { open: true, away: true }, [[lee, 'Thirty seconds, no more.', at(9, 49)]])
  add('sketchpad', 'Sketchpad app', undefined, [noor, sam], { unread: 1 }, [[noor, 'Undo works across layers now.', at(9, 12)]])
  // One asks you in, and you ask the other.
  const invites = (id: string, title: string, chat?: string): Partial<Message> => ({ invitation: { title, group: 'g-' + id, url: `https://hilltop.example/join#${id}`, chat } })
  add('mika', 'Mika', undefined, [mika, sam], { unnamed: true, unread: 1 }, [[mika, 'I pushed the new title screen.', at(8, 55)], [sam, '**Join Tiny Kart**', at(8, 58), invites('kart', 'Tiny Kart', 'kart')], [mika, '**Join Comic Reader**', at(9, 2), invites('comic', 'Comic Reader')]])

  if (kind === 'deleted-thread') {
    kartTalk[2]!.replies = { count: 1, last_at: at(9, 50), from: [authorOf(robin)] }
    messages['kart/k8'] = [kartTalk[2]!, { id: 'k10', chat: 'kart', pos: 5, at: at(9, 50), kind: 'message', from: authorOf(robin), text: 'The second one, with the bridge.', thread: 'k8', in_chat: false }]
  }
  return { groups, chats, elsewhere, messages, links, attention, mine, account, devices, email, invitations, seq: 1 }
}

/** Pictures for the cards, drawn here. */
export function samplePicture(id: string) {
  const [, name, w, h] = id.match(/^(\w+)-(\d+)x(\d+)/) ?? [], width = Number(w ?? 800), height = Number(h ?? 500)
  const [sky, hill, sun] = ({ painterly: ['#9cc3e6', '#4f8a66', '#ffeec2'], pixel: ['#2c2a5e', '#3d6b5b', '#ffe08a'], flat: ['#ffd062', '#27567d', '#ffffff'], menu: ['#e6edf5', '#165dc3', '#ff8f5a'] } as Record<string, string[]>)[name ?? ''] ?? ['#dce4ec', '#8494a5', '#526173']
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 800 ${800 * height / width}" preserveAspectRatio="xMidYMid slice"><rect width="800" height="3200" fill="${sky}"/><circle cx="590" cy="150" r="70" fill="${sun}"/><path d="M0 330Q200 180 420 320T800 300V3200H0Z" fill="${hill}"/><rect x="330" y="380" width="150" height="60" rx="18" fill="#e2553f"/><circle cx="365" cy="445" r="26" fill="#15202c"/><circle cx="450" cy="445" r="26" fill="#15202c"/></svg>`
  return { url: 'data:image/svg+xml,' + encodeURIComponent(svg), width, height }
}

let state: State | undefined
const clone = <T>(v: T): T => structuredClone(v)
const sampleKind = (): SampleKind => {
  const p = typeof location !== 'undefined' ? new URLSearchParams(location.search).get('sample') : null
  const valid: SampleKind[] = ['groups', 'one', 'none', 'many', 'agents-many', 'agents-absent', 'agents-none', 'deleted-thread', 'questions', 'asked', 'asked-first', 'note', 'invite-account']
  return valid.includes(p as SampleKind) ? (p as SampleKind) : 'groups'
}
const getState = () => (state ??= makeSeed(sampleKind()))

/** Read-only screen data plus minimal preview actions for dev-mode visual checks. */
export function runSample(args: string[], input = ''): unknown {
  const s = getState(), cmd = args[0], pos: string[] = [], flags: Record<string, string> = {}, picks: number[] = []
  for (let i = 1; i < args.length; i++) {
    const a = args[i]!
    if (a.startsWith('--')) { const eq = a.indexOf('='); if (eq > 0) flags[a.slice(2, eq)] = a.slice(eq + 1); else if (a === '--choice') picks.push(Number(args[++i])); else if (!['local', 'unlisted', 'also-to-chat', 'from-json', 'pass', 'take-back'].includes(a.slice(2))) flags[a.slice(2)] = args[++i] ?? 'true' }
    else pos.push(a)
  }
  const chat = (id: string) => s.chats.find(c => c.id === id) ?? s.elsewhere.find(c => c.id === id)
  switch (cmd) {
    case 'status': {
      const c = chat(pos[0]!)!
      for (const room of [c, s.groups.find(g => g.general === c.id)]) {
        const mine = room?.members.find(isMe)
        if (mine) mine.status = input
      }
      return clone(c)
    }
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
    case 'search': return { messages: [] }
    case 'shared': return { pictures: [], files: [], links: [], decisions: [] }
    case 'links': return clone(s.links[pos[0]!] ?? [])
    case 'wake': return clone(s.attention[pos[0]!] ?? { mode: 'people' })
    case 'browse': {
      const general = s.groups.find(g => g.id === pos[0])?.general
      return clone([...s.chats, ...s.elsewhere].filter(c => c.group === pos[0] && c.listed && c.id !== general).map<OpenChat>(c => ({
        id: c.id, title: c.title, members: c.members.map(authorOf), count: c.members.length, last_at: c.last_at, joined: s.chats.some(o => o.id === c.id) || undefined,
      })))
    }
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
    case 'read': case 'unread': {
      const c = chat(pos[0]!)!
      if (!flags.thread) { c.unread = 0; c.marked_unread = cmd === 'unread' || undefined }
      return clone(c)
    }
    case 'answer': case 'close': {
      const lists = Object.entries(s.messages).filter(([k]) => k === pos[0] || k.startsWith(pos[0] + '/')).map(([, l]) => l), m = lists.flat().find(m => m.id === pos[1]), q = m?.question
      if (!m || !q) throw new SampleError('no_question', 'That message is not a question.')
      const from = authorOf(chat(pos[0]!)!.members.find(isMe)!), given: { each?: Said[]; text?: string } = args.includes('--from-json') ? JSON.parse(input) : { text: input }
      const whole = (a?: Answer) => !!a && (a.pass || !!a.text || !q.questions || a.each?.length === q.questions.length), had = whole(q.mine)
      if (cmd === 'close') q.closed = { by: from, choices: picks, ...given, at: Date.now() }
      else {
        q.answers = (q.answers ?? []).filter(a => !isMe(a.from)); q.mine = undefined
        if (!args.includes('--take-back')) { q.mine = { from, choices: picks, each: given.each, text: given.text || undefined, pass: args.includes('--pass') || undefined, at: Date.now() }; q.answers.push(q.mine) }
        for (const [i, o] of (q.choices ?? []).entries()) o.by = [...(o.by ?? []).filter(a => !isMe(a)), ...(q.mine?.choices?.includes(i + 1) ? [from] : [])]
        for (const [n, p] of (q.questions ?? []).entries()) for (const [i, o] of (p.choices ?? []).entries()) o.by = [...(o.by ?? []).filter(a => !isMe(a)), ...(q.mine?.each?.find(s => s.question === n + 1)?.choices?.includes(i + 1) ? [from] : [])]
        q.answered += Number(whole(q.mine)) - Number(had)
      }
      q.waiting = !whole(q.mine) && !q.closed; if (q.closed) q.can_close = undefined
      const c = chat(pos[0]!)!; if (c.asks?.message === m.id && !q.waiting) c.asks = undefined
      return clone(m)
    }
    case 'ignore': s.invitations = s.invitations.filter(o => o.id !== pos[0]); return { ignored: true }
    case 'invite':
      if (flags.username?.toLowerCase() === 'nobody') throw new SampleError('no_user', `Nobody with that username can be invited.`)
      if (flags.to) {
        const m = [...s.groups, ...s.chats].flatMap(o => o.members).find(m => m.contact === flags.to)!, place = chat(pos[0]!)?.group ?? 'g' + pos[0]
        ;(s.links[place] ??= []).push({ id: `l-${++s.seq}`, history: 'now', state: 'open', mine: true, made_by: 'Sam', for_person: { name: m.name, contact: flags.to, icon: m.icon } })
        return { name: m.name, contact: flags.to, state: 'sent' }
      }
      return flags.username ? { username: flags.username, state: 'sent' } : { id: `l-${++s.seq}`, url: `https://hilltop.example/join#${'a'.repeat(43)}` }
    case 'prompt': return { prompt: 'Join this Hilltop chat with `hilltop join`.' }
    default: return {}
  }
}
