import assert from 'node:assert/strict'
import { test } from 'node:test'
import { canEdit, canHushAgents, hasAgents, isBlankDraft, lastToSpeak, looksAgain, nextDraft, overlooked, patience } from '../src/lib/chats.ts'
import type { Author, Chat, Member, Message } from '../src/lib/types.ts'

const sam: Member = { seat: 's1', name: 'Sam', label: 'Sam', kind: 'person', mine: true, state: 'active', read_to: 10 }
const robin: Member = { seat: 's2', name: 'Robin', label: 'Robin', kind: 'person', state: 'active', read_to: 10 }
const finch: Member = { seat: 's2', agent: 'Finch', name: 'Finch', label: 'Finch (Robin’s agent)', kind: 'agent', owner: 'Robin', state: 'active', read_to: 8 }
const wren: Member = { seat: 's1', agent: 'Wren', name: 'Wren', label: 'Wren (Sam’s agent)', kind: 'agent', owner: 'Sam', mine: true, state: 'active', read_to: 8 }

const author = (m: Member): Author => ({ seat: m.seat, agent: m.agent, name: m.name, label: m.label, mine: m.mine })
const chat = (more: Partial<Chat> = {}): Chat => ({ id: 'kart', title: 'Tiny Kart', state: 'active', members: [sam, robin, finch, wren], unread: 0, pending: 0, head: 10, agents_paused: true, ...more })
const msg = (id: string, from: Member, text: string, more: Partial<Message> = {}): Message => ({ id, chat: 'kart', pos: 1, at: 100_000, kind: 'message', from: author(from), text, ...more })

test('agents wait switch and hush button visibility', () => {
  const waiting = chat({ agents_paused: true })
  assert.equal(hasAgents(waiting), true)
  assert.equal(canHushAgents(waiting), false)

  const answering = chat({ agents_paused: false })
  assert.equal(hasAgents(answering), true)
  assert.equal(canHushAgents(answering), true)

  const noAgents = chat({ members: [sam, robin], agents_paused: false })
  assert.equal(hasAgents(noAgents), false)
  assert.equal(canHushAgents(noAgents), false)

  const left = chat({ state: 'left', agents_paused: false })
  assert.equal(hasAgents(left), false)
  assert.equal(canHushAgents(left), false)
})

test('only your own sent words can be edited', () => {
  const c = chat(), mine = msg('m1', sam, 'Second one it is.')
  assert.equal(canEdit(c, mine), true)
  assert.equal(canEdit(c, msg('m2', robin, 'First one')), false)
  assert.equal(canEdit(c, msg('m3', wren, 'Tuning updated')), false)
  assert.equal(canEdit(c, { ...mine, text: '' }), false)
  assert.equal(canEdit(c, { ...mine, local: true }), false)
  assert.equal(canEdit(c, { ...mine, failed: 'No connection' }), false)
  assert.equal(canEdit(chat({ state: 'left' }), mine), false)
})

test('the auto-inserted @name goes whole on delete and stays out', () => {
  // An untouched @name is blank so Send stays disabled.
  assert.equal(isBlankDraft('@Finch ', '@Finch'), true)
  assert.equal(isBlankDraft('@Finch and with 0.8?', '@Finch'), false)

  // One press of delete removes the trailing space -> clears the whole name and marks it removed.
  const deleted = nextDraft('@Finch ', '@Finch', '@Finch')
  assert.deepEqual(deleted, { draft: '', named: '' })

  // Typed by hand afterwards, it is a message like any other.
  assert.equal(isBlankDraft('@Finch', deleted.named), false)
  assert.deepEqual(nextDraft('', '', '@Finch'), { draft: '@Finch', named: '' })

  // Adding words keeps the name; changing the prefix forgets it.
  assert.deepEqual(nextDraft('@Finch ', '@Finch', '@Finch hello'), { draft: '@Finch hello', named: '@Finch' })
  assert.deepEqual(nextDraft('@Finch ', '@Finch', 'Hi @Finch '), { draft: 'Hi @Finch ', named: '' })
})

test('who spoke last in a thread', () => {
  const f = msg('k4', finch, '200 laps')
  assert.equal(lastToSpeak([f])?.agent, 'Finch')
  assert.equal(lastToSpeak([msg('k1', robin, 'Corner slides'), msg('r1', sam, 'Checking'), msg('r2', finch, 'Try 0.7')])?.agent, 'Finch')
  assert.equal(lastToSpeak([msg('k1', robin, 'Corner slides'), msg('r1', finch, 'Try 0.7'), msg('r2', robin, 'Sounds good')])?.name, 'Robin')
  // Before replies arrive, the first message's replies summary knows who wrote them.
  assert.equal(lastToSpeak([msg('k1', robin, 'Corner slides', { replies: { count: 2, last_at: 2, from: [author(sam), author(finch)] } })])?.agent, 'Finch')
  assert.equal(lastToSpeak([msg('k1', sam, 'My thread')]), undefined)
})

test('who has not seen a message after a minute', () => {
  const ask = msg('k8', sam, '@Finch and @Wren, try rain?', {
    pos: 8, at: 100_000,
    mentions: [author(wren), author(finch), author(robin)],
    seen_by_refs: [{ seat: robin.seat }],
  })
  const c = chat()
  assert.equal(overlooked(c, [ask], ask.at + patience - 1000), undefined)
  assert.equal(looksAgain(c, [ask], ask.at), ask.at + patience)
  assert.equal(looksAgain(c, [ask], ask.at + patience + 1000), undefined)
  assert.equal(overlooked(c, [ask], ask.at + patience + 1000)?.words, 'Finch and Wren haven’t seen this yet')

  // Seen by Wren leaves only Finch.
  const seenWren: Message = { ...ask, seen_by_refs: [{ seat: wren.seat, agent: wren.agent }] }
  assert.equal(overlooked(c, [seenWren], ask.at + patience + 1000)?.words, 'Finch hasn’t seen this yet')

  // An answer, reaction or replying dots all count as seeing it.
  const answer = msg('k9', finch, 'On it', { pos: 9, at: ask.at + 5000 })
  assert.equal(overlooked(c, [seenWren, answer], ask.at + patience + 1000), undefined)
  const reacted: Message = { ...seenWren, reactions: [{ emoji: '👍', by: [author(finch)] }] }
  assert.equal(overlooked(c, [reacted], ask.at + patience + 1000), undefined)
  const replying = chat({ members: [sam, robin, { ...finch, replying: [{ until: ask.at + patience + 5000 }] }, wren] })
  assert.equal(overlooked(replying, [seenWren], ask.at + patience + 1000), undefined)

  // Offline or not yet sent: nobody can tell.
  assert.equal(overlooked(c, [ask], ask.at + patience + 1000, true), undefined)
  assert.equal(overlooked(chat({ offline: true }), [ask], ask.at + patience + 1000), undefined)
  assert.equal(overlooked(c, [{ ...ask, pos: undefined }], ask.at + patience + 1000), undefined)
})
