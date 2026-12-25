import assert from 'node:assert/strict'
import { test } from 'node:test'
import { detailOf, linksIn, nameOfShared, sharedIn, titleOfShared } from '../src/lib/shared.ts'
import type { Message } from '../src/lib/types.ts'

const said = (text: string, files?: Message['files']): Message => ({ id: 'k1', chat: 'c', pos: 1, at: 1, kind: 'message', text, files, from: { seat: 's', name: 'Robin', label: 'Robin' } })

test('each thing is listed with its kind, and code is code', () => {
  const m = said('See https://github.com/tinykart/hilltop/pull/12, [the **new** plan](https://example.org/plan) and lee@example.org\n```\ncurl https://example.org/a\n```\n`https://example.org/b`',
    [{ id: 'a', name: 'corner.png', size: 9, picture: true, width: 4, height: 3 }, { id: 'b', name: 'laps.csv', size: 9 }])
  assert.deepEqual((['pictures', 'files', 'links'] as const).map(k => sharedIn(k, [m]).map(nameOfShared)), [['corner.png'], ['laps.csv'], ['hilltop #12', 'the new plan']])
  assert.deepEqual(sharedIn('links', [m]).map(i => detailOf(i, 1).startsWith('example.org, ')), [false, true])
  assert.deepEqual(linksIn('https://example.org/x twice https://example.org/x').length, 1)
})
test('it is named after what there is', () => {
  assert.deepEqual([titleOfShared(['pictures', 'files', 'links']), titleOfShared(['files', 'links']), titleOfShared(['links'])], ['Pictures, Files and Links', 'Files and Links', 'Links'])
})
