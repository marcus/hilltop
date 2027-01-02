import assert from 'node:assert/strict'
import { test } from 'node:test'
import { draftPlaces, folding, matching, placeIn } from '../src/lib/found.ts'
import type { Chat, Message } from '../src/lib/types.ts'

test('where words are in a text', () => {
  const at = (text: string, words: string, begins?: boolean) => { const p = placeIn(text, words, begins); return p && text.slice(...p) }
  assert.equal(at('Une CAFÉ-crème', 'cafe'), 'CAFÉ'); assert.equal(at('Cafe\u0301 noir', 'café n'), 'Cafe\u0301 n')
  assert.deepEqual(placeIn('Unlapped. Lap it.', 'lap', true), [10, 13]); assert.deepEqual(placeIn('Unlapped. Lap it.', 'lap'), [2, 5])
  assert.equal(placeIn('Windmill', 'mill', true), undefined); assert.equal(at('🏁 lap', 'lap', true), 'lap'); assert.equal(placeIn('ghost', ''), undefined)
})

test('a chat is found by its title or by who is in it', () => {
  const m = (name: string, mine = false) => ({ seat: name, name, label: name, mine, kind: 'person' as const, state: 'active', read_to: 0 })
  const chat = { title: 'Tiny Kart', members: [m('Sam', true), m('Robin'), m('Róisín')] } as Chat
  assert.deepEqual(matching(chat, 'tiny'), []); assert.deepEqual(matching(chat, 'ro'), ['Robin', 'Róisín']); assert.deepEqual(matching(chat, 'sam'), ['You']); assert.equal(matching(chat, 'ghost'), undefined)
})

test('what is opened to show the words', () => {
  const m = { id: 'm', text: 'The corner.\n\n```\nlap(1)\nlap(45)\n```\n\n| a |\n|--|\n| gate |' } as Message
  assert.deepEqual(folding(m, 'lap(45)'), ['m', 'm/1']); assert.deepEqual(folding(m, 'gate'), ['m', 'm/2']); assert.deepEqual(folding(m, 'corner'), ['m'])
})

test('drafts belong to real message boxes, including a picture without words', () => {
  const chat = { id: 'kart', state: 'active' } as Chat
  const get = (id: string) => id === chat.id ? chat : undefined
  const words = { kart: 'Lap 2', 'kart/a': '@Finch ', 'kart/b': '   ', gone: 'Old' }, names = { 'kart/a': '@Finch' }
  const drafts = draftPlaces(words, names, { kart: [{}], 'kart/a': [{}], share: [{}] }, get)
  assert.deepEqual(drafts.map(d => [d.place, d.thread]), [['kart', undefined], ['kart/a', 'a']])
  assert.deepEqual(draftPlaces(words, names, {}, get).map(d => d.place), ['kart'])
})
