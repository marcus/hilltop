import assert from 'node:assert/strict'
import { test } from 'node:test'
import groups from '../src/lib/emoji.json' with { type: 'json' }
import { find, quick, toned, type Group } from '../src/lib/emoji.ts'
import { linksIn } from '../src/lib/markdown.ts'

const all = groups as unknown as Group[], first = (typed: string) => find(all, typed)[0]?.[0]

test('finding an emoji', () => {
  for (const [typed, want] of [['rocket', '🚀'], ['thumbs up', '👍'], ['red heart', '❤️'], ['PARTY', '🥳'], ['👍🏽', '👍'], ['❤', '❤️']]) assert.equal(first(typed!), want, typed)
  assert.equal(first('no such thing'), undefined)
  for (const e of quick) assert.equal(first(e), e)
})

test('colors of skin', () => {
  assert.equal(toned('👍', 0), '👍')
  assert.equal(toned('👍', 3), '👍🏽')
  assert.equal(toned('✌️', 1), '✌🏻')
  assert.equal(toned('🧑‍🚀', 5), '🧑🏿‍🚀')
})

test('the links in a message, once each and never from code', () => {
  assert.deepEqual(linksIn('See https://example.com/a, [the plan](https://example.com/b) and https://example.com/a again.\n\n`https://example.com/c`\n\n```\nhttps://example.com/d\n```\n- https://example.com/e'), ['https://example.com/a', 'https://example.com/b', 'https://example.com/e'])
})
