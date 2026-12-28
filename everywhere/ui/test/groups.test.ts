import assert from 'node:assert/strict'
import { test } from 'node:test'
import { aloneHeading, canAddChat, cannotAdd, chatsInGroup, emptyNewChat, groupLetters, isNewChatOpen, isNewChatReady, isWholeGroup, memberAddress, openChatMembers, orderedGroups, removalFrom, settleNewChat, sidebarLines } from '../src/lib/groups.ts'
import type { Chat, ChatGroup, Member } from '../src/lib/types.ts'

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

  // Cannot add Finch to an unlisted chat without Robin.
  const unlisted = chat('c-u', 'Track ideas', { group: kart.id, members: [sam, lee] })
  assert.equal(cannotAdd(finch, unlisted, all, []), 'Only with Robin')
  assert.equal(cannotAdd(finch, unlisted, all, ['s2/']), undefined)
})

test('group helpers: letters, whole group, removal, browse members, address clash', () => {
  assert.equal(groupLetters('Tiny Kart'), 'TK')
  assert.equal(groupLetters('Sound'), 'S')

  const gen = chat('c-gen', 'General', { group: kart.id, listed: true, members: kart.members })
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
