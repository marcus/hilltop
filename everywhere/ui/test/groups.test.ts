import assert from 'node:assert/strict'
import { test } from 'node:test'
import { about, absence, audience, canDelete, compactRoster, isGone, withoutWords, whose } from '../src/lib/chats.ts'
import { aloneGroup, aloneHeading, cannotAdd, chatsInGroup, chatsOf, countLine, directWith, emptyNewChat, everyGroup, groupLetters, invited, isAlone, isListed, isNewChatReady, isStranded, isWholeGroup, knownPeople, memberAddress, mentionsFor, myAgentDetail, myAgentsOutside, onlyChat, orderedGroups, removalFrom, roomsOf, settleNewChat, sidebarLines, stranded, tileColor, whoIsIn } from '../src/lib/groups.ts'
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

test('the compact roster keeps a person with their agents and bounds one very large group', () => {
  const roster = [[sam, wren], [lee], [robin, finch]]
  assert.deepEqual(compactRoster(roster, 4), [[sam, wren], [lee]])
  assert.deepEqual(compactRoster(roster, 5), roster)
  assert.deepEqual(compactRoster(roster, 1), [[sam]])
})

test('the list has pinned chats, groups with their chats, and people', () => {
  const gen = chat('c-gen', 'General', { group: kart.id, listed: true, members: kart.members })
  const sound = chat('c-sound', 'Sound', { group: kart.id, listed: true, unread: 2 })
  const friday = chat('c-fri', 'Friday build', { group: kart.id, listed: true })
  const tracks = chat('c-tracks', 'Track ideas', { group: kart.id })
  const dm = chat('c-dm', 'Robin', { group: kart.id, direct: true, unread: 1 })
  const sgen = chat('c-sgen', 'General', { group: synth.id, listed: true })
  const pinned = chat('c-pin', 'Menu', { group: kart.id, pinned_at: 10 })
  const lone = chat('c-lone', 'Comic Reader', { since: 2 }), mika = chat('c-mika', 'Mika', { automatic_title: true })
  const looking = chat('c-look', 'Trailer', { state: 'open', group: kart.id, listed: true })
  const groups = [{ ...kart, since: 3, joinable: 2 }, { ...synth, since: 1 }], all = [pinned, gen, sound, friday, tracks, dm, sgen, lone, mika]
  const ids = (folded: string[], selection?: string, look?: Chat) => sidebarLines(groups, all, new Set(folded), selection, look).map(l => 'count' in l ? `${l.id} ${l.count}` : l.id)

  // A group with one chat is a line, and so is a chat by itself that has a name. The one you look inside isn't one more to join.
  assert.deepEqual(ids([], 'c-gen', looking), ['c-pin', 'group/g-synth', 'group/gc-lone', 'group/g-kart', 'c-gen', 'c-fri', 'c-sound', 'c-tracks', 'c-look', 'joinable/g-kart 1', 'people', 'c-mika', 'c-dm'])
  // A folded one shows what is unread, what asks and what is open.
  assert.deepEqual(ids([kart.id], 'c-tracks').slice(3, 8), ['group/g-kart', 'c-sound', 'c-tracks', 'folded/g-kart 2', 'people'])
  assert.deepEqual(chatsOf(sidebarLines(groups, all, new Set())).map(c => c.id), ['c-pin', 'c-sgen', 'c-lone', 'c-gen', 'c-fri', 'c-sound', 'c-tracks', 'c-mika', 'c-dm'])

  // Two people of one name say which group they are from.
  const other = chat('c-dm2', 'Robin', { group: synth.id, direct: true })
  assert.deepEqual(sidebarLines(groups, [...all, other], new Set()).flatMap(l => l.kind === 'person' ? [[l.id, l.group?.title]] : []), [['c-mika', undefined], ['c-dm', 'Tiny Kart'], ['c-dm2', 'Pocket Synth']])
})

test('a chat by itself is a group once it has a name or three people', () => {
  const two = chat('c1', 'Robin', { automatic_title: true, members: [sam, wren, robin, finch] })
  assert.equal(isAlone(two), false)
  assert.equal(isAlone({ ...two, members: [sam, robin, lee] }), true)
  assert.equal(isAlone({ ...two, automatic_title: undefined }), true)
  assert.equal(isAlone({ ...two, automatic_title: undefined, group: kart.id }), false)
  const g = aloneGroup({ ...two, automatic_title: undefined, title: 'Sketchpad app', pinned_at: 4, since: 7 })
  assert.deepEqual([g.id, g.general, g.pinned_at, g.since, g.alone], ['gc1', 'c1', 4, 7, true])
  assert.equal(onlyChat([two], g)?.id, 'c1')
  assert.deepEqual(everyGroup([kart], [two, { ...two, id: 'c2', members: kart.members }]).map(g => g.id), ['g-kart', 'gc2'])
})

test('groups go by their pin and then by when you came', () => {
  assert.deepEqual(orderedGroups([{ ...kart, since: 9 }, { ...synth, since: 4 }]).map(g => g.id), ['g-synth', 'g-kart'])
  assert.deepEqual(orderedGroups([{ ...synth, since: 4 }, { ...kart, since: 9, pinned_at: 5 }]).map(g => g.id), ['g-kart', 'g-synth'])
})

test('chatsInGroup orders General, named chats, then direct chats', () => {
  const gen = chat('c-gen', 'General', { group: kart.id, listed: true })
  const z = chat('c-z', 'Zebra', { group: kart.id, listed: true })
  const a = chat('c-a', 'Audio', { group: kart.id, listed: false })
  const dm = chat('c-dm', 'Aardvark', { group: kart.id, direct: true })
  assert.deepEqual(chatsInGroup([dm, z, a, gen], kart).map(c => c.id), ['c-gen', 'c-a', 'c-z', 'c-dm'])
})

test('how many are in a group, and the color of its letters', () => {
  assert.equal(countLine(kart.members), '3 people, 2 agents')
  assert.equal(countLine([sam]), '1 person')
  assert.equal(countLine([sam, wren, robin, { ...lee, state: 'left' }]), '2 people, 1 agent')
  // The same as in the apps: the sum of the letters of the ID, in eight colors.
  assert.deepEqual(['g', 'ga', 'gab', 'g0f3c'].map(id => tileColor({ id }).color), ['#4c5bc4', '#c44a1c', '#0b7d70', '#2f6fbf'])
  // Someone chose another. One from a newer Hilltop isn't known here.
  assert.deepEqual(['pink', 'plaid'].map(color => tileColor({ id: 'g', icon: { color, picture: '' } }).name), ['pink', 'indigo'])
  assert.equal(aloneGroup(chat('c1', 'Climbing', { icon: { color: 'teal' } })).icon?.color, 'teal')
})

test('a new chat needs a name, and people when it is only for some', () => {
  const all = kart.members, blank = emptyNewChat(), named = { ...blank, title: 'Sound' }
  assert.equal(isNewChatReady(blank), false)
  assert.equal(isNewChatReady(named), true)
  assert.equal(isNewChatReady(named, true), false)
  assert.equal(isNewChatReady({ ...named, group: 'Tiny Kart' }, true), true)
  assert.equal(isNewChatReady({ ...named, picks: true }), false)
  assert.equal(isNewChatReady({ ...named, picks: true, people: ['s2/'] }), true)

  // Somebody’s agent goes when they do. Your own is never without you.
  assert.deepEqual(settleNewChat({ ...named, picks: true, people: ['s2/Finch', 's1/Wren'] }, all).people, ['s1/Wren'])
  assert.deepEqual(settleNewChat({ ...named, people: ['s2/Finch'] }, all).people, ['s2/Finch'])
  assert.equal(isStranded(all, wren, ['s2/', 's3/']), false)
  assert.deepEqual(stranded(all, ['s1/Wren', 's2/Finch', 's3/']).map(m => m.name), ['Finch'])
  assert.deepEqual(stranded(all, ['s2/Finch', 's2/']).map(m => m.name), [])
  // An agent on its own computer matches its human uniquely by owner name.
  const remote: Member = { seat: 's99', agent: 'Pip', name: 'Pip', label: 'Pip (Robin’s agent)', kind: 'agent', owner: 'Robin', state: 'in', read_to: 5 }
  assert.equal(isStranded([...all, remote], remote, ['s3/']), true)
  assert.equal(isStranded([...all, remote], remote, ['s2/']), false)

  // Finch can't be added to a chat for a few without Robin.
  const few = chat('c-u', 'Track ideas', { group: kart.id, members: [sam, lee] })
  assert.equal(cannotAdd(finch, few, all, []), 'Only with Robin')
  assert.equal(cannotAdd(finch, few, all, ['s2/']), undefined)
  assert.equal(cannotAdd(wren, few, all, []), undefined)
})

test('the chats on a group’s page, and who is in them', () => {
  const gen = chat('c-gen', 'General', { group: kart.id, listed: true, members: kart.members }), tracks = chat('c-tracks', 'Track ideas', { group: kart.id, members: [lee, sam] })
  const left = chat('c-trailer', 'Trailer', { group: kart.id, listed: true, state: 'left' }), dm = chat('c-dm', 'Robin', { group: kart.id, direct: true })
  const rooms = roomsOf(kart, [tracks, gen, left, dm], [{ id: 'c-trailer', title: 'Trailer', members: [{ seat: 's2', name: 'Robin', label: 'Robin' }, { seat: 's3', name: 'Lee', label: 'Lee' }] }, { id: 'c-tracks', title: 'Track ideas', joined: true }])
  assert.deepEqual(rooms.map(r => [r.title, r.who, r.listed, !!r.chat]), [['General', 'Everyone', true, true], ['Track ideas', 'You and Lee', false, true], ['Trailer', 'Robin and Lee', true, false]])
  assert.equal(whoIsIn([lee, robin, sam], kart), 'You, Lee, and Robin')
})

test('people you know from elsewhere, once each', () => {
  const kit: Member = { seat: 's7', name: 'Kit', label: 'Kit', kind: 'person', state: 'in', read_to: 0, contact: 'k-kit' }
  const me = { ...sam, contact: 'k-sam' }, group: ChatGroup = { ...kart, since: 1, members: [me, { ...lee, contact: 'k-lee' }, kit, finch] }
  const later = chat('c-kit', 'Kit the Kart', { automatic_title: true, since: 5, members: [me, { ...kit, seat: 's8', name: 'Kit P.' }, { ...sam, mine: undefined, seat: 's9', contact: 'k-sam' }] })
  assert.deepEqual(knownPeople([group], [later]).map(k => [k.name, k.member.seat, k.room.id]), [['Kit P.', 's8', 'c-kit'], ['Lee', 's3', 'g-kart']])
  assert.deepEqual(knownPeople([{ ...group, state: 'left' }], []), [])
  const dm = chat('c-dm', 'Kit', { group: kart.id, direct: true, members: [me, kit] })
  assert.equal(directWith([later, dm], 'k-kit')?.id, 'c-dm')
  assert.equal(directWith([dm], 'k-lee'), undefined)
})

test('group helpers: letters, whole group, removal, address clash', () => {
  assert.equal(groupLetters('Tiny Kart'), 'TK')
  assert.equal(groupLetters('Sound'), 'S')

  const gen = chat('c-gen', 'General', { group: kart.id, listed: true, members: kart.members })
  const genBare = chat('c-gen', 'General', { group: kart.id, members: kart.members })
  assert.equal(isListed(genBare, kart), true)
  assert.equal(isWholeGroup(gen, kart), true)
  assert.equal(removalFrom(gen, lee, kart, false), undefined)
  assert.equal(removalFrom({ ...gen, id: 'c-other', title: 'Track ideas' }, robin, kart, false), 'Remove Robin and Finch from Track ideas')
  assert.equal(removalFrom({ ...gen, id: kart.id, title: kart.title }, robin, kart, true), 'Remove Robin and Finch from Tiny Kart')
  assert.equal(aloneHeading(gen, kart), 'It’s just you here')
  assert.equal(aloneHeading({ ...gen, id: 'c-new' }, kart), 'Anyone in Tiny Kart can join')
  assert.equal(aloneHeading(gen, kart, ['Kit']), 'Kit is invited')
  assert.equal(aloneHeading(gen, kart, ['Kit', '@noor']), 'Kit and @noor are invited')
  assert.equal(invited({ id: 'l', history: 'now', state: 'open', for_person: { name: 'Kit', contact: 'k' } }), 'Kit')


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

  // @w in a chat for a few without Wren offers Add Wren, while @f does NOT offer Finch when Robin isn't there.
  const few = chat('c-u', 'Track ideas', { group: kart.id, members: [sam, lee] })
  assert.deepEqual(mentionsFor('w', few, kart).map(m => [m.label, !!m.adds]), [['Add Wren', true]])
  assert.deepEqual(mentionsFor('f', few, kart), [])
  // In one for everyone without Robin, @f DOES offer Add Finch.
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
