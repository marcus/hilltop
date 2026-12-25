import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { test } from 'node:test'
import { codeOf, inOrder, isWholePairing, lastActive, pairingIn, strongPassword } from '../src/lib/devices.ts'
import { qr } from '../src/lib/qr.ts'

const secret = 'Ab3-_'.repeat(9).slice(0, 43), link = `https://example.com/pair#${secret}`

test('a pairing link, however it was copied', () => {
  for (const typed of [link, ` ${link}\n`, `Add this one: ${link} please`, `hilltop:${link}`, codeOf(link), link.replace('#', '%23')]) {
    assert.equal(pairingIn(typed), link)
    assert.ok(isWholePairing(typed))
  }
  const local = `http://127.0.0.1:7480/pair#${secret}`
  assert.equal(pairingIn(codeOf(local)), local)
  assert.ok(!isWholePairing(link.slice(0, -1)))
  for (const other of ['', 'hello', `https://example.com/join#${secret}`, 'https://example.com/pair']) assert.equal(pairingIn(other), undefined)
})

test('when a device was last used, and which comes first', () => {
  const now = 1_800_000_000_000, day = 86_400_000, at = (ms: number) => lastActive({ id: 'a', last_seen_at: now - ms }, now)
  assert.deepEqual([at(0), at(-5000), at(89_000), at(90_000), at(day), at(20 * day), at(800 * day)], ['Active just now', 'Active just now', 'Active just now', 'Active 1 minute ago', 'Active 1 day ago', 'Active 2 weeks ago', 'Active 2 years ago'])
  assert.equal(lastActive({ id: 'a', last_seen_at: 0 }, now), 'Recently active')
  assert.deepEqual(inOrder([{ id: 'a', last_seen_at: 1 }, { id: 'b', last_seen_at: 3 }, { id: 'c', last_seen_at: 2, current: true }]).map(d => d.id), ['c', 'b', 'a'])
})

test('a strong password', () => {
  const many = Array.from({ length: 200 }, strongPassword)
  for (const one of many) assert.match(one, /^([a-hj-km-np-zA-HJ-NP-Z2-9]{5}-){3}[a-hj-km-np-zA-HJ-NP-Z2-9]{5}$/)
  assert.equal(new Set(many).size, many.length)
})

// Each of these was read back by another program's reader when it was written down.
test('a code a camera reads', () => {
  const print = (text: string) => { const rows = qr(text)!; return [rows.length, createHash('sha256').update(rows.map(r => r.map(Number).join('')).join('\n')).digest('hex').slice(0, 16)] }
  assert.deepEqual([print('hilltop'), print(codeOf(link)), print('Tiny Kart '.repeat(17))], [[21, 'e28476cd4853c39a'], [37, '7d91533be59e029e'], [53, 'd32135a43c366362']])
  assert.equal(qr('x'.repeat(300)), undefined)
})
