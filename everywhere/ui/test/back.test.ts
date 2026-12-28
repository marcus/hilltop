import assert from 'node:assert/strict'
import { test } from 'node:test'

test('Back closes what lies on top, whichever was drawn first', async () => {
  // As much of a phone as phone.ts looks at.
  const style = { setProperty() {} }, page = Object.assign(new EventTarget(), { HilltopPhone: {} })
  Object.assign(globalThis, { window: page, document: { documentElement: { style, classList: { add() {} } } } })
  const { closes } = await import('../src/lib/back.ts')
  const closed: string[] = [], gone: Record<string, () => void> = {}
  const open = (name: string, on?: number) => (gone[name] = closes(() => { closed.push(name); gone[name]!() }, on))
  const back = () => !page.dispatchEvent(new Event('hilltop-back', { cancelable: true }))
  open('sheet'); open('thread', 2); open('chat', 1); open('its page', 4)
  for (let i = 0; i < 4; i++) assert.ok(back())
  assert.deepEqual(closed, ['its page', 'sheet', 'thread', 'chat'])
  assert.equal(back(), false)
})
