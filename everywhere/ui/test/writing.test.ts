import assert from 'node:assert/strict'
import { test } from 'node:test'
import cases from './writing.json' with { type: 'json' }
import { linesOf, markdownOf, merged, run, textOf, type Block, type Line } from '../src/lib/rich.ts'
import { blocks, inline } from '../src/lib/markdown.ts'
import { Written } from '../src/lib/written.ts'
import type { Format } from '../src/lib/typing.ts'

/** Changes the words the way the box does. */
function follow(steps: string[]) {
  const w = new Written()
  const find = (s: string) => { const at = w.string.indexOf(s); assert.ok(at >= 0, `no ${s} in ${w.string}`); return at }
  for (const step of steps) {
    const [, verb, rest] = step.match(/^(\w+) ?([^]*)$/)!, s = rest!
    switch (verb) {
      case 'start': w.show(s); break
      case 'type': for (const c of s) if (c === '\n') w.newLine(); else w.change(w.from, w.to, c); break
      case 'select': { const at = find(s); w.moved(at, at + s.length); break }
      case 'after': { const at = find(s) + s.length; w.moved(at, at); break }
      case 'before': { const at = find(s); w.moved(at, at); break }
      case 'all': w.selectAll(); break
      case 'press': w.apply(s as Format); break
      case 'link': w.setLink(s || undefined); break
      case 'paste': w.paste(s); break
      case 'pastePlain': w.pastePlain(s); break
      case 'delete': if (!w.unformats()) w.change(w.from === w.to ? Math.max(0, w.from - 1) : w.from, w.to, ''); break
      case 'deleteForward': w.change(w.from, w.from === w.to ? w.to + 1 : w.to, ''); break
      case 'in': assert.ok(w.indent(1)); break
      case 'out': assert.ok(w.indent(-1)); break
      case 'up': assert.ok(w.leaveCode(false)); break
      case 'down': assert.ok(w.leaveCode(true)); break
      case 'undo': w.undo(); break
      case 'redo': w.redo(); break
      case 'got': assert.equal(w.markdown, s, steps.join(' | ')); break
      case 'shows': assert.equal(w.string, s, steps.join(' | ')); break
      case 'on': assert.equal([...w.formats].sort().join(' '), s, steps.join(' | ')); break
      default: assert.fail(step)
    }
  }
}
for (const [name, list] of Object.entries(cases)) if (Array.isArray(list)) test(name, () => { for (const steps of list) follow(steps) })

test('an input method', () => {
  const w = new Written()
  w.change(0, 0, '*'); w.change(1, 1, '*'); w.took('**書', 3, 3); w.change(3, 3, '*'); w.change(4, 4, '*')
  assert.equal(w.markdown, '**書**')
  w.show('**速い**'); w.took('速い日本', 4, 4); w.took('速い日本語', 5, 5); assert.equal(w.markdown, '**速い日本語**')
  w.show('- one'); w.took('one二', 4, 4); assert.equal(w.markdown, '- one二')
})
// An Android keyboard composes nearly every word. The draft and Send go by what is there so far, and the words themselves wait.
test('a word that is still being composed', () => {
  const w = new Written()
  w.show('**fast** '); const so = w.soon('fast kar', 8, 8)
  assert.equal(so.markdown, '**fast** kar'); assert.equal(w.markdown, '**fast** ')
  w.took('fast kart', 9, 9); assert.equal(w.markdown, '**fast** kart')
})

/** The same numbers each time. */
function roller(seed: bigint) { return (n: number) => { seed = BigInt.asUintN(64, seed * 6364136223846793005n + 1442695040888963407n); return Number((seed >> 33n) % BigInt(n)) } }
const bits = ['kart', ' ', 'a', '*', '**', '_', '`', '``', '~', '~~', '[', ']', '(x)', '](x)', '\\', '<b>', '<b', '>', '&amp;', '!', '.', '書', 'é', '1. ', '- ', '> ', '# ', '|', 'https://example.org/a_b', 'https://', 'www.example.org/a_b*', 'robin@example.org']
function anything(roll: (n: number) => number): Line[] {
  return Array.from({ length: 1 + roll(5) }, () => {
    const kinds: Block[] = [{ kind: 'text' }, { kind: 'text' }, { kind: 'text' }, { kind: 'quote' }, { kind: 'quote' }, { kind: 'code' }, { kind: 'heading', level: 1 + roll(6) }, { kind: 'bullet', depth: roll(3) }, { kind: 'number', n: 1 + roll(20), depth: roll(3) }]
    const block = kinds[roll(9)]!, isCode = block.kind === 'code'
    return { block, runs: merged(Array.from({ length: 1 + roll(4) }, () => run(Array.from({ length: 1 + roll(3) }, () => bits[roll(bits.length)]!).join(''), !isCode && roll(4) === 0 ? roll(16) : 0, !isCode && roll(9) === 0 ? 'https://example.org/b' : undefined))) }
  })
}
const said = (s: string) => inline(s).map(p => p.text).join('')
test('everything survives being sent, and reads as it was written', () => {
  const roll = roller(7n)
  for (let i = 0; i < 6000; i++) {
    const lines = anything(roll), sent = markdownOf(lines), back = linesOf(sent), why = JSON.stringify(lines) + '\n' + sent
    assert.deepEqual(back.map(textOf), lines.map(textOf), why)
    assert.deepEqual(back.map(l => l.block), lines.map(l => l.block), why)
    const read = blocks(sent).flatMap(b => b.kind === 'code' ? b.code.split('\n') : b.kind === 'list' ? b.items.map(i => said(i.text)) : b.kind === 'table' ? [] : said(b.text).split('\n')).filter(s => s.trim())
    assert.deepEqual(read, lines.map(textOf).filter(s => s.trim()), why)
  }
})
