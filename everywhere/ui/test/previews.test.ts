import assert from 'node:assert/strict'
import test from 'node:test'
import { isBeside, isIn, shape, spoken } from '../src/lib/previews.ts'

test('a preview is for a link that is still there', () => {
  assert.ok(isIn('https://kartclub.example/corners', 'Look: https://kartclub.example/corners'))
  assert.ok(isIn('https://www.kartclub.example', 'See www.kartclub.example.'))
  assert.ok(!isIn('https://kartclub.example/corners', 'Look: https://kartclub.example/'))
})
test('a picture keeps its shape, within reason', () => {
  const url = 'https://kartclub.example'
  assert.equal(shape({ url, picture: { id: 'a', width: 720, height: 900 } }), 1)
  assert.equal(shape({ url, video: url + '/lap.mp4' }), 16 / 9)
  assert.ok(isBeside({ url, picture: { id: 'a', width: 200, height: 200 } }))
  assert.ok(!isBeside({ url, picture: { id: 'a', width: 200, height: 200 }, video: url + '/lap.mp4' }))
  assert.equal(spoken({ url, title: 'One lap', host: 'kartclub.example', video: url + '/lap.mp4' }), 'Video, One lap, kartclub.example')
})
