import assert from 'node:assert/strict'
import { test } from 'node:test'
import { joined, newsOf, parts, placeOf, renewed } from '../src/lib/chats.ts'
import type { Message } from '../src/lib/types.ts'

const m = (pos: number | undefined, more: Partial<Message> = {}): Message => ({ id: 'm' + (pos ?? 'x'), chat: 'c', pos, at: pos ?? 99, kind: 'message', text: '', ...more })
const ids = (all: Message[]) => all.map(o => o.id).join(' ')

test('a place is a chat or a thread in it', () => {
  assert.equal(placeOf('c'), 'c'); assert.equal(placeOf('c', 't'), 'c/t')
  assert.deepEqual(parts('c'), ['c', undefined]); assert.deepEqual(parts('c/t'), ['c', 't'])
})

test('a fetched page joins what is here', () => {
  const waiting = m(undefined, { local: true })
  // Earlier ones stay when the two meet, and so does what is on its way.
  assert.deepEqual([ids(joined('c', [m(1), m(2), m(3), waiting], [m(3), m(4)], 2).all), joined('c', [m(1), m(2), m(3)], [m(3), m(4)], 2).more], ['m1 m2 m3 m4 mx', undefined])
  // With a gap between them, only the page is certain.
  assert.deepEqual([ids(joined('c', [m(1), m(2)], [m(5), m(6)], 2).all), joined('c', [m(1), m(2)], [m(5), m(6)], 2).more], ['m5 m6', true])
  // Your own message may be here before the page is, and is no sign that nothing is missing.
  assert.deepEqual([ids(joined('c', [m(1), m(2), m(7)], [m(6), m(7)], 2).all), joined('c', [m(1), m(2), m(7)], [m(6), m(7)], 2).more], ['m6 m7', true])
  assert.equal(ids(joined('c/m1', [m(1), m(2), m(8)], [m(1), m(7), m(8)], 3).all), 'm1 m7 m8')
  // What is no longer in a whole short chat goes.
  assert.equal(ids(joined('c', [m(1), m(2)], [m(2)], 5).all), 'm2')
})

test('a thread keeps its first message first', () => {
  const all = joined('c/m1', [m(1), m(5), m(6), m(7)], [m(1), m(7), m(8)], 3)
  assert.equal(ids(all.all), 'm1 m5 m6 m7 m8')
  // The first message alone doesn't make the two meet.
  assert.equal(ids(joined('c/m1', [m(1), m(2)], [m(1), m(7), m(8)], 3).all), 'm1 m7 m8')
})

test('a part read again has each message once', () => {
  const waiting = m(undefined, { local: true })
  // One still on its way comes last and has no place. What was here isn't kept a second time.
  assert.equal(ids(renewed('c', [m(3), m(4), waiting], [m(3), m(4), waiting])), 'm3 m4 mx')
  // What has gone goes, and what lies further on stays.
  assert.equal(ids(renewed('c', [m(3), m(4), m(5), m(6)], [m(3), m(5)])), 'm3 m5 m6')
  // A thread's first message stays first.
  assert.equal(ids(renewed('c/m1', [m(1), m(5), m(6), waiting], [m(1), m(5), m(6), waiting])), 'm1 m5 m6 mx')
})

test('what is new in a thread', () => {
  const robin = { seat: 'r', name: 'Robin', label: 'Robin' }, lee = { seat: 'l', name: 'Lee', label: 'Lee' }, you = { seat: 's', name: 'Sam', label: 'Sam', mine: true }
  const first = (from: typeof robin, by: typeof robin[], unread: number) => m(1, { from, replies: { count: 3, last_at: 1, from: by, unread } })
  assert.equal(newsOf(first(robin, [you, lee], 1)), 'Lee replied to Robin')
  assert.equal(newsOf(first(you, [lee], 1)), 'Lee replied to you')
  assert.equal(newsOf(first(lee, [lee], 1)), 'Lee replied')
  assert.equal(newsOf(first(you, [lee, robin], 2)), '2 new replies to you')
})
