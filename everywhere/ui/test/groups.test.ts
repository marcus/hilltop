import assert from 'node:assert/strict'
import { test } from 'node:test'
import { about, absence, audience, canDelete, isGone, onlyChats, terms, withoutWords, whose } from '../src/lib/chats.ts'
import { aloneHeading, canAddChat, canLimit, cannotAdd, canStartIn, chatsInGroup, emptyNewChat, groupLetters, groupRoom, isListed, isNewChatOpen, isNewChatReady, isStranded, isUnlisted, isWholeGroup, memberAddress, mentionsFor, myAgentDetail, myAgentsOutside, openChatAsChat, openChatMembers, orderedGroups, removalFrom, settleNewChat, sidebarLines, stranded } from '../src/lib/groups.ts'
import { cleanUsername, invitationLine, invitationTitle, isInvitationGone } from '../src/lib/invitations.ts'
import type { Chat, ChatGroup, Member, Message, MyAgent } from '../src/lib/types.ts'

const sam: Member = { seat: 's1', name: 'Sam', label: 'Sam', kind: 'person', mine: true, state: 'in', read_to: 5 }
const wren: Member = { seat: 's1', agent: 'Wren', name: 'Wren', label: 'Wren (Sam’s agent)', kind: 'agent', owner: 'Sam', mine: true, state: 'in', read_to: 5 }
const robin: Member = { seat: 's2', name: 'Robin', label: 'Robin', kind: 'person', state: 'in', read_to: 5, can_remove: true }
const finch: Member = { seat: 's2', agent: 'Finch', name: 'Finch', label: 'Finch (Robin’s agent)', kind: 'agent', owner: 'Robin', state: 'in', read_to: 5, can_remove: true }
const lee: Member = { seat: 's3', name: 'Lee', label: 'Lee', kind: 'person', state: 'in', read_to: 5, can_remove: true }

const kart: ChatGroup = { id: 'g-kart', title: 'Tiny Kart', state: 'active', members: [sam, wren, robin, finch, lee], general: 'c-gen' }
const synth: ChatGroup = { id: 'g-synth', title: 'Pocket Synth', state: 'active', members: [sam, lee], general: 'c-sgen' }

const chat = (id: string, title: string, more: Partial<Chat> = {}): Chat => ({
  id, title, state: 'active', members: [sam, robin], unread: 0, pending: 0, head: 2, last_at: 1000, ...more,
})

test('sidebar lines order pinned, groups (with folding), and loose chats', () => {
  const gen = chat('c-gen', 'General', { group: kart.id, listed: true, members: kart.members })
  const sound = chat('c-sound', 'Sound', { group: kart.id, listed: true, unread: 2 })
  const friday = chat('c-fri', 'Friday build', { group: kart.id, listed: true })
  const tracks = chat('c-tracks', 'Track ideas', { group: kart.id, listed: false })
  const dm = chat('c-dm', 'Robin', { group: kart.id, direct: true, unread: 1 })
  const sgen = chat('c-sgen', 'General', { group: synth.id, listed: true })
  const pinned = chat('c-pin', 'Pinned', { pinned_at: 10 })
  const loose = chat('c-loose', 'Mika')
  const looking = chat('c-look', 'Trailer', { state: 'open', group: kart.id, listed: true })

  const all = [pinned, gen, sound, friday, tracks, dm, sgen, loose]

  // Unfolded: pinned -> Tiny Kart (General, Friday build, Sound, Track ideas, Trailer, Robin) -> Pocket Synth -> Mika
  const lines = sidebarLines([kart, synth], all, new Set(), 'c-gen', looking)
  assert.deepEqual(lines.map(l => l.id), ['c-pin', 'group/g-kart', 'c-gen', 'c-fri', 'c-sound', 'c-tracks', 'c-look', 'c-dm', 'group/g-synth', 'c-sgen', 'c-loose'])

  // Folded Tiny Kart still shows unread (Sound, Robin) and the open selection (Track ideas).
  const folded = sidebarLines([kart, synth], all, new Set([kart.id]), 'c-tracks')
  assert.deepEqual(folded.map(l => l.id), ['c-pin', 'group/g-kart', 'c-sound', 'c-tracks', 'c-dm', 'group/g-synth', 'c-sgen', 'c-loose'])
})

test('orderedGroups puts pinned groups first and preserves order for unpinned', () => {
  const pinned = { ...synth, pinned_at: 5 }
  assert.deepEqual(orderedGroups([kart, pinned]).map(g => g.id), ['g-synth', 'g-kart'])
})

test('chatsInGroup orders General, named chats, then direct chats', () => {
  const gen = chat('c-gen', 'General', { group: kart.id, listed: true })
  const z = chat('c-z', 'Zebra', { group: kart.id, listed: true })
  const a = chat('c-a', 'Audio', { group: kart.id, listed: false })
  const dm = chat('c-dm', 'Aardvark', { group: kart.id, direct: true })
  assert.deepEqual(chatsInGroup([dm, z, a, gen], kart).map(c => c.id), ['c-gen', 'c-a', 'c-z', 'c-dm'])
})

test('new chat defaults open/unlisted and drops stranded agents', () => {
  const all = kart.members
  const blank = emptyNewChat()
  assert.equal(isNewChatOpen(blank, all), true)
  assert.equal(isNewChatReady(blank, all), false)
  assert.equal(isNewChatReady({ ...blank, title: 'Sound' }, all), true)

  // Picking a person switches default to Unlisted and is ready even without a title (direct chat).
  const withRobin = { ...blank, people: ['s2/'] }
  assert.equal(isNewChatOpen(withRobin, all), false)
  assert.equal(isNewChatReady(withRobin, all), true)

  // Picking an agent without its person stays Open until explicitly switched to Unlisted.
  const onlyFinch = { ...blank, people: ['s2/Finch'] }
  assert.equal(isNewChatOpen(onlyFinch, all), true)
  const forcedUnlisted = settleNewChat({ ...onlyFinch, chosen: false }, onlyFinch, all)
  assert.deepEqual(forcedUnlisted.people, [])

  // Your own agent is never stranded in a new chat because you are always in it.
  assert.equal(isStranded(all, wren, ['s2/', 's3/']), false)
  assert.deepEqual(stranded(all, ['s1/Wren', 's2/Finch', 's3/']).map(m => m.name), ['Finch'])
  assert.deepEqual(stranded(all, ['s2/Finch', 's2/']).map(m => m.name), [])
  // An agent on its own computer matches its human uniquely by owner name.
  const remote: Member = { seat: 's99', agent: 'Pip', name: 'Pip', label: 'Pip (Robin’s agent)', kind: 'agent', owner: 'Robin', state: 'in', read_to: 5 }
  assert.equal(isStranded([...all, remote], remote, ['s3/']), true)
  assert.equal(isStranded([...all, remote], remote, ['s2/']), false)

  // Cannot add Finch to an unlisted chat without Robin.
  const unlisted = chat('c-u', 'Track ideas', { group: kart.id, members: [sam, lee] })
  assert.equal(cannotAdd(finch, unlisted, all, []), 'Only with Robin')
  assert.equal(cannotAdd(finch, unlisted, all, ['s2/']), undefined)
  assert.equal(cannotAdd(wren, unlisted, all, []), undefined)
})

test('group helpers: letters, whole group, removal, browse members, address clash', () => {
  assert.equal(groupLetters('Tiny Kart'), 'TK')
  assert.equal(groupLetters('Sound'), 'S')

  const gen = chat('c-gen', 'General', { group: kart.id, listed: true, members: kart.members })
  const genBare = chat('c-gen', 'General', { group: kart.id, members: kart.members })
  assert.equal(isListed(genBare, kart), true)
  assert.equal(isUnlisted(genBare, kart), false)
  assert.equal(isWholeGroup(gen, kart), true)
  assert.equal(removalFrom(gen, lee, kart, false), undefined)
  assert.equal(removalFrom({ ...gen, id: 'c-other', title: 'Track ideas' }, robin, kart, false), 'Remove Robin and Finch from Track ideas')
  assert.equal(removalFrom({ ...gen, id: kart.id, title: kart.title }, robin, kart, true), 'Remove Robin and Finch from Tiny Kart')
  assert.equal(canAddChat(chat('c-lone', 'Mika')), true)
  assert.equal(canAddChat(gen), false)
  assert.equal(aloneHeading(gen, kart), 'Anyone in Tiny Kart can join')

  assert.equal(openChatMembers({ id: 'c-gen', title: 'General', members: kart.members.map(m => ({ seat: m.seat, agent: m.agent, name: m.name, label: m.label, mine: m.mine })) }, kart), 'Everyone')
  assert.equal(openChatMembers({ id: 'c-t', title: 'Trailer', members: [{ seat: 's1', name: 'Sam', label: 'Sam', mine: true }, { seat: 's3', name: 'Lee', label: 'Lee' }] }, kart), 'You and Lee')

  // Clashing names use seat / seat:agent.
  const robin2: Member = { ...robin, seat: 's9' }
  assert.equal(memberAddress(lee, [sam, robin, robin2, lee]), 'Lee')
  assert.equal(memberAddress(robin, [sam, robin, robin2, lee]), 's2')
  assert.equal(memberAddress(finch, [sam, finch, { ...finch, seat: 's9' }]), 's2:Finch')
})

test('phase 3: agent absence, own agents outside, @mentions that add, and deleting', () => {
  const quietFinch: Member = { ...finch, listening: false }
  const waitingScout: Member = { seat: 's1', agent: 'Scout', name: 'Scout', label: 'Scout (Sam’s agent)', kind: 'agent', owner: 'Sam', mine: true, device_name: 'Workshop desktop', waiting: true, state: 'in', read_to: 5 }
  assert.equal(absence(quietFinch), 'Not\u00a0listening')
  assert.equal(absence(waitingScout), 'Not\u00a0here\u00a0yet')
  assert.equal(whose(quietFinch), 'Robin’s agent · Not\u00a0listening')
  assert.equal(whose(waitingScout), 'your agent · Not\u00a0here\u00a0yet')
  assert.equal(about(waitingScout, false), 'Your agent · Workshop desktop · Not\u00a0here\u00a0yet')
  assert.equal(about(waitingScout, true), 'Agent · Workshop desktop · Not\u00a0here\u00a0yet')

  const mine: MyAgent[] = [
    { id: 'a1', name: 'Wren', here: true, listening: true },
    { id: 'a2', name: 'Scout', device: 'Workshop desktop' },
    { id: 'a3', name: 'Pip', here: true, listening: false },
  ]
  assert.equal(myAgentDetail(mine[0]!), 'On this computer')
  assert.equal(myAgentDetail(mine[1]!), 'Workshop desktop')
  assert.equal(myAgentDetail(mine[2]!), 'On this computer · Not\u00a0listening')
  const withWren = chat('c-w', 'General', { group: kart.id, listed: true, members: [sam, wren, robin] })
  assert.deepEqual(myAgentsOutside(mine, withWren).map(a => a.name), ['Scout', 'Pip'])

  // @w in an unlisted chat without Wren offers Add Wren, while @f does NOT offer Finch when Robin isn't in the unlisted chat.
  const unlisted = chat('c-u', 'Track ideas', { group: kart.id, members: [sam, lee] })
  assert.deepEqual(mentionsFor('w', unlisted, kart).map(m => [m.label, !!m.adds]), [['Add Wren', true]])
  assert.deepEqual(mentionsFor('f', unlisted, kart), [])
  // In an open chat without Robin, @f DOES offer Add Finch.
  const open = chat('c-o', 'Sound', { group: kart.id, listed: true, members: [sam, lee] })
  assert.deepEqual(mentionsFor('f', open, kart).map(m => [m.label, !!m.adds]), [['Add Finch', true]])
  // Once a present member's full name is typed, autocomplete closes.
  assert.deepEqual(mentionsFor('lee', open, kart), [])

  // Deleting own sent messages: gone without replies, kept with replies.
  const msg: Message = { id: 'm1', chat: open.id, pos: 2, at: 1000, kind: 'message', from: { seat: 's1', name: 'Sam', label: 'Sam', mine: true }, text: 'Hello' }
  assert.equal(canDelete(open, msg), true)
  assert.equal(canDelete(open, { ...msg, pos: undefined }), false)
  assert.equal(canDelete(open, { ...msg, from: { seat: 's2', name: 'Robin', label: 'Robin' } }), false)
  const gone = withoutWords(msg)
  assert.equal(gone.deleted, true)
  assert.equal(gone.text, '')
  assert.equal(isGone(gone), true)
  assert.equal(isGone({ ...gone, replies: { count: 1, last_at: 2000, from: [] } }), false)
})

test('phase 4: personal invitations, usernames, and link audience', () => {
  assert.equal(cleanUsername('  @@sam '), 'sam')
  assert.equal(invitationTitle({ id: 'i1', group_title: 'Comic Reader' }), 'Comic Reader')
  assert.equal(invitationTitle({ id: 'i2', group_title: '' }), 'A chat')
  assert.equal(invitationLine({ id: 'i1', from: 'Juniper', username: 'juniper' }), 'Juniper (@juniper) invited you')
  assert.equal(invitationLine({ id: 'i2', username: 'juniper' }), '@juniper invited you')
  assert.equal(invitationLine({ id: 'i3', from: 'Juniper' }), 'Juniper invited you')
  assert.equal(isInvitationGone({ id: 'i1', state: 'gone' }), true)
  assert.equal(isInvitationGone({ id: 'i1' }), false)
  assert.equal(audience({ id: 'l1', history: 'now', state: 'open', for_username: 'juniper' }), 'For @juniper')
})

test('someone who can only chat', () => {
  // Their row says so to everyone, and so does a link that lets someone in that way.
  const kit: Member = { seat: 's4', name: 'Kit', label: 'Kit', kind: 'person', invited_by: 'Sam', only_chat: true, can_limit: true, state: 'in', read_to: 5 }
  const pip: Member = { seat: 's4', agent: 'Pip', name: 'Pip', label: 'Pip (Kit’s agent)', kind: 'agent', owner: 'Kit', only_chat: true, can_limit: true, state: 'in', read_to: 5 }
  assert.deepEqual([about(kit), about(pip, true), about(pip), about(lee)], ['Invited by Sam · ' + onlyChats, 'Agent', 'Kit’s agent · ' + onlyChats, ''])
  assert.equal(terms({ id: 'l1', history: 'now', state: 'open', mine: true, only_chat: true }, 0), 'From you · ' + onlyChats)

  // One seat is one choice, on the person's row. An agent with a seat of its own has it itself.
  const all: ChatGroup = { ...kart, members: [...kart.members, kit, pip] }, ideas = chat('c-u', 'Track ideas', { group: kart.id, members: [sam, kit, pip, lee] })
  assert.deepEqual([kit, pip, lee].map(m => canLimit(ideas, m, all)), [true, false, false])
  assert.equal(canLimit({ ...ideas, members: [sam, pip] }, pip, all), false)
  assert.equal(canLimit(ideas, { ...pip, seat: 's9' }, all), true)
  assert.equal(canLimit({ ...ideas, state: 'left' }, kit, all), false)

  // What brings someone in isn't offered, in the chat or its group. Another group is as it was.
  const guest = { ...all, only_chat: true }, open = chat('c-o', 'Sound', { group: kart.id, listed: true, members: [sam, lee] })
  assert.deepEqual([guest, synth].map(canStartIn), [false, true])
  assert.equal(canAddChat(chat('c-lone', 'Mika', { only_chat: true })), false)
  assert.deepEqual(mentionsFor('f', { ...open, only_chat: true }, guest), [])
  assert.deepEqual(mentionsFor('l', { ...open, only_chat: true }, guest).map(m => m.label), ['Lee'])
  assert.equal(groupRoom(guest).only_chat, true)
  assert.equal(groupRoom({ ...all, can_limit: true }).can_limit, true)
  assert.equal(openChatAsChat({ id: 'c-t', title: 'Trailer' }, guest).only_chat, true)
})
