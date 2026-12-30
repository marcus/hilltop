import assert from 'node:assert/strict'
import { test } from 'node:test'
import { closest, moved, sideOf, squareOf, whole, zoomed } from '../src/lib/crop.ts'
import { faceOf, photoAt, picture } from '../src/lib/icons.ts'
import type { Chat, Member } from '../src/lib/types.ts'

const name = 'ab'.repeat(32), here = `/home/sam/.local/state/hilltop/pictures/${name}.jpg`

test('a face has the picture its member has now', () => {
  const robin: Member = { seat: 's2', name: 'Robin', label: 'Robin', icon: 'bird-3', picture: here, kind: 'person', state: 'active', read_to: 0 }
  const finch: Member = { seat: 's2', agent: 'Finch', name: 'Finch', label: 'Finch (Robin’s agent)', icon: 'sky-5', kind: 'agent', state: 'active', read_to: 0 }
  const chat = { id: 'kart', title: 'Tiny Kart', state: 'active', members: [robin, finch], unread: 0, pending: 0, head: 0 } as Chat
  assert.equal(faceOf(chat, { seat: 's2', name: 'Robin', label: 'Robin', icon: 'bird-3' }).photo, here)
  assert.equal(faceOf(chat, finch).photo, undefined)
  // Someone who left has only what the message says.
  assert.equal(faceOf(chat, { seat: 's9', name: 'Lee', label: 'Lee', icon: 'bird-1' }).photo, undefined)
})

test('a picture is asked for by name, and the drawn icon stands in until it is here', async () => {
  assert.equal(photoAt(here), '/picture/face-' + name)
  assert.equal(photoAt(`C:\\Users\\Sam\\pictures\\${name}.jpg`), '/picture/face-' + name)
  assert.equal(photoAt(''), undefined)
  assert.equal(photoAt('/home/sam/me.jpg'), undefined)
  const real = globalThis.fetch, asked: string[] = []
  globalThis.fetch = (async (address: string) => { asked.push(address); return asked.length === 1 ? new Response(null, { status: 404 }) : new Response(new Uint8Array([1, 2, 3])) }) as typeof fetch
  try {
    const drawn = picture('bird-3', 'person'), pause = () => new Promise(done => setTimeout(done, 20))
    assert.equal(picture('bird-3', 'person', here), drawn)
    await pause()
    // It wasn't there the first time.
    assert.equal(picture('bird-3', 'person', here), drawn)
    await pause()
    const photo = picture('bird-3', 'person', here)
    assert.match(photo, /^blob:/)
    assert.equal(picture('bird-3', 'person', here), photo)
    assert.notEqual(picture('bird-3', 'person', here, true), photo)
    assert.deepEqual(asked, ['/picture/face-' + name, '/picture/face-' + name])
  } finally { globalThis.fetch = real }
})

test('the picture always fills the circle', () => {
  const all = whole(400, 200)
  assert.deepEqual(squareOf(all), { x: 0.25, y: 0, side: 0.5 })
  // Dragged to the right, it shows what is at the left, and stops at the edge.
  assert.deepEqual(squareOf(moved(all, 9, 9)), { x: 0, y: 0, side: 0.5 })
  const near = moved(zoomed(all, 2), -9, -9)
  assert.deepEqual(squareOf(near), { x: 0.75, y: 0.25, side: 0.25 })
  // Further away again, it still fills it.
  assert.deepEqual(squareOf(zoomed(near, 1)), { x: 0.5, y: 0, side: 0.5 })
  assert.equal(sideOf(zoomed(all, 99)), 200 / closest)
  assert.equal(zoomed(all, 0).zoom, 1)
})
