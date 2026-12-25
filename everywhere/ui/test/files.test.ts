import assert from 'node:assert/strict'
import { test } from 'node:test'
import { rowsOf, single, sizeText, summaryOf, symbolOf } from '../src/lib/files.ts'

const f = (name: string, more = {}) => ({ id: name, name, size: 1, ...more })

test('sizes read as they do in the Finder', () => {
  assert.deepEqual([0, 1, 900, 48_200, 999_600, 12_400_000, 64_000_000, 1_250_000_000].map(sizeText), ['Zero KB', '1 byte', '900 bytes', '48 KB', '1 MB', '12.4 MB', '64 MB', '1.25 GB'])
})
test('pictures together have two or three to a row and none left over', () => {
  assert.deepEqual([1, 2, 3, 4, 5, 6, 7, 8, 10].map(n => rowsOf(Array(n).fill(0)).map(r => r.length)), [[1], [2], [3], [2, 2], [2, 3], [3, 3], [2, 2, 3], [2, 3, 3], [2, 2, 3, 3]])
})
test('one picture keeps its shape and is never enlarged', () => {
  assert.deepEqual([[64, 64], [1600, 1000], [900, 9000]].map(([width, height]) => single({ width, height })), [{ width: 64, height: 64 }, { width: 400, height: 250 }, { width: 107, height: 320 }])
})
test('what a file is', () => {
  assert.deepEqual([f('lap.MOV', { type: 'video/quicktime' }), f('laps.csv'), f('kart.blend'), f('drift.lua'), f('notes'), f('scan.heic'), f('.zip')].map(symbolOf), ['film', 'table', 'cube', 'code', 'file', 'photo', 'file'])
  const picture = { picture: true, width: 4, height: 3 }
  assert.deepEqual([summaryOf([f('a', picture)]), summaryOf([f('a.csv')]), summaryOf([f('a', picture), f('b', picture)]), summaryOf([f('a', picture), f('b')])], ['Picture', 'a.csv', '2 pictures', '2 files'])
})
