import assert from 'node:assert/strict'
import { test } from 'node:test'
import drawn from '../src/from-apps/icons.json' with { type: 'json' }
import { about, isWhole, linkIn, removal, terms } from '../src/lib/chats.ts'
import { changes, colored } from '../src/lib/code.ts'
import { pick } from '../src/lib/icons.ts'
import { blocks, clean, gist, words, type Span } from '../src/lib/markdown.ts'

/** Spans written short: b, i, s and c for the styles, @ for a mention, > for a link. */
const short = (spans: Span[]) => spans.map(s => {
  const style = (s.bold ? 'b' : '') + (s.italic ? 'i' : '') + (s.strike ? 's' : '') + (s.code ? 'c' : '') + (s.mention ? '@' : '')
  return (style ? `{${style}:${s.text}}` : s.text) + (s.link ? `>${s.link}<` : '')
}).join('')

test('formatting', () => {
  for (const [typed, want] of [
    ['a **bold** and *slanted* and ~~gone~~ word', 'a {b:bold} and {i:slanted} and {s:gone} word'],
    ['***both*** __b__ _i_', '{bi:both} {b:b} {i:i}'],
    ['**a *b* c**', '{b:a }{bi:b}{b: c}'],
    ['snake_case_name and 2 * 3 * 4', 'snake_case_name and 2 * 3 * 4'],
    ['`a * b` and ``a ` b``', '{c:a * b} and {c:a ` b}'],
    ['an \\*asterisk\\* and `open', 'an *asterisk* and `open'],
    ['**not closed', '**not closed'],
    ['x &lt; y &amp; &#x202E;z', 'x < y & \ufffdz'],
    ['<b>words</b>', '<b>words</b>'],
  ]) assert.equal(short(words(typed!)), want)
})

test('links', () => {
  for (const [typed, want] of [
    ['See https://example.org/a_b_c.', 'See https://example.org/a_b_c>https://example.org/a_b_c<.'],
    ['(https://example.org/x_(y))', '(https://example.org/x_(y)>https://example.org/x_(y)<)'],
    ['[the plan](https://example.org/plan)', 'the plan>https://example.org/plan<'],
    ['https://github.com/tinykart/hilltop/pull/12', 'hilltop #12>https://github.com/tinykart/hilltop/pull/12<'],
    ['https://github.com/tinykart/hilltop/blob/main/src/Corner.swift#L40-L52', 'Corner.swift:40-52>https://github.com/tinykart/hilltop/blob/main/src/Corner.swift#L40-L52<'],
    ['https://github.com/tinykart/hilltop/pull/12?x=1', 'https://github.com/tinykart/hilltop/pull/12?x=1>https://github.com/tinykart/hilltop/pull/12?x=1<'],
    ['[hilltop #14](https://elsewhere.example/14)', 'hilltop #14>https://elsewhere.example/14< (elsewhere.example)'],
    ['[log in at bank.example](https://elsewhere.example)', 'log in at bank.example>https://elsewhere.example< (elsewhere.example)'],
    ['[run](javascript:alert(1))', 'run'],
    ['[run](file:///etc/passwd)', 'run'],
    ['write to sam@example.org', 'write to sam@example.org>mailto:sam@example.org<'],
  ]) assert.equal(short(words(typed!)), want)
})

test('mentions', () => {
  assert.equal(short(words('Second one it is. @Wren, can you?', ['Wren', 'Sam'])), 'Second one it is. {@:@Wren}, can you?')
  assert.equal(short(words('@Mary Ann and `@Sam`', ['Mary', 'Mary Ann', 'Sam'])), '{@:@Mary Ann} and {c:@Sam}')
  assert.equal(short(words('sam@wren.example and foo@wren and @wrenly and `@wren/tools` and @wren/tools', ['Wren'])), 'sam@wren.example>mailto:sam@wren.example< and foo@wren and @wrenly and {c:@wren/tools} and @wren/tools')
  assert.equal(short(words('(@Wren) **@Wren**', ['Wren'])), '({@:@Wren}) {b@:@Wren}')
  assert.equal(short(words('`a`@Sam, 7@Sam and @Sams', ['Sam'])), '{c:a}{@:@Sam}, 7@Sam and @Sams')
})

test('blocks', () => {
  assert.deepEqual(blocks('# Laps\nOne\nTwo\n\n- a\n  - b\n1. c\n> said\n```go\nx := 1\n```\nend').map(b => b.kind), ['heading', 'paragraph', 'list', 'quote', 'code', 'paragraph'])
  assert.deepEqual(blocks('| a | b |\n|---|--:|\n| 1 | `x|y` |')[0], { kind: 'table', header: ['a', 'b'], edges: ['left', 'right'], rows: [['1', '`x|y`']] })
  assert.deepEqual(blocks('````\n```\n````'), [{ kind: 'code', code: '```', language: '' }])
  assert.equal(gist('**Slow** the kart\ndown\n\nmore'), 'Slow the kart down')
  assert.equal(clean('a\u202eb\r\nc'), 'a\ufffdb\nc')
})

test('code', () => {
  assert.deepEqual(colored('let a = "b" // c', 'swift').filter(p => p.kind).map(p => [p.kind, p.text]), [['word', 'let'], ['string', '"b"'], ['comment', '// c']])
  assert.equal(colored("don't stop 0.55", '').filter(p => p.kind).map(p => p.text).join(), '0.55')
  assert.deepEqual(changes('--- a\n+++ b\n@@ -1,2 +1,1 @@\n--- x\n same\n+y').map(c => c.kind), ['about', 'about', 'about', 'removed', 'same', 'added'])
})

test('the same icons as the apps', () => {
  for (const p of drawn.picks) assert.equal(pick(p.kind as 'person' | 'agent', p.id, p.taken, p.usual || undefined), p.icon, JSON.stringify(p))
})

test('invitations', () => {
  const key = 'a'.repeat(43)
  assert.equal(linkIn(`Come! https://chat.example.org/join/%23${key} now`), `https://chat.example.org/join/#${key}`)
  assert.ok(isWhole(`https://chat.example.org/join#${key}`)); assert.ok(!isWhole('https://chat.example.org/join#abc'))
})

test('who someone is in Chat Info, and what removing them does', () => {
  const m = (name: string, seat: string, more = {}) => ({ name, seat, label: name, kind: 'person' as const, state: 'in', read_to: 0, ...more })
  const agent = (name: string, seat: string, more = {}) => m(name, seat, { kind: 'agent', agent: name, ...more })
  const sam = m('Sam', '1', { mine: true, invited_by: 'Robin' }), wren = agent('Wren', '1', { mine: true, owner: 'Sam', device_name: 'studio' })
  const lee = m('Lee', '2', { can_remove: true }), juniper = agent('Juniper', '2', { owner: 'Lee', can_remove: true }), noor = m('Noor', '3')
  const chat = { id: 'c', title: 'Tiny Kart', state: 'active', members: [sam, wren, lee, juniper, noor], unread: 0, pending: 0, head: 0 }
  assert.deepEqual([about(sam), about(wren), about(wren, true), about(juniper), about(noor)], ['You · Invited by Robin', 'Your agent · studio', 'Agent · studio', 'Lee’s agent', ''])
  // Everyone who goes with them is named before anyone is removed.
  assert.deepEqual(chat.members.map(o => removal(chat, o)), [undefined, 'Remove Wren', 'Remove Lee and Juniper', 'Remove Lee and Juniper', undefined])
  assert.equal(removal({ ...chat, state: 'left' }, lee), undefined)
  assert.equal(terms({ id: 'l', history: 'all', state: 'open', made_by: 'Robin' }, 0), 'From Robin')
})
