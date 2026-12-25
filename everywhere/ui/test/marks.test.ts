import assert from 'node:assert/strict'
import { test } from 'node:test'
import { clean } from '../src/lib/guess.ts'
import { Marker } from '../src/lib/marker.ts'
import { along, around, boundsOf, lineOf, middle, partsOf, readMarkup, toward, unitFor, written, type Mark, type Point } from '../src/lib/marks.ts'
import { after, follow, goOn, sent } from '../src/lib/numbered.ts'

// The cases of MarkupTests.swift and PictureMarksTests.swift.

const editor = (w = 1200, h = 900) => new Marker({ w, h })
function stroke(e: Marker, points: Point[], lift = true) { e.press({ at: points[0]! }, 8); e.drag(points.slice(1).map(at => ({ at }))); if (lift) e.lift() }
/** By hand: a little off everywhere, the same way each time. */
const shaky = (p: Point[], by = 3) => p.map(([x, y], i): Point => [x + Math.sin(i * 0.9) * by, y + Math.cos(i * 1.3) * by])
const path = (c: Point[]) => [...c.slice(1).flatMap((b, i) => Array.from({ length: 24 }, (_, k) => toward(c[i]!, b, k / 24))), c.at(-1)!]
const ring = (x: number, y: number, rx: number, ry: number, turn = 2 * Math.PI) => Array.from({ length: 61 }, (_, i): Point => { const t = 0.4 + i / 60 * turn; return [x + Math.cos(t) * rx, y + Math.sin(t) * ry] })
const near = (a: number, b: number, by: number) => assert.ok(Math.abs(a - b) <= by, `${a} is not ${b}`)
const pen = (points: Point[]): Mark => ({ id: 'A', kind: 'pen', color: 'red', width: 1, unit: 1.4, points })
const kindsOf = (e: Marker) => e.markup.marks.map(m => m.kind)

test('rough shapes become clean', () => {
  assert.equal(clean(pen(shaky(ring(400, 300, 120, 115))))?.kind, 'oval')
  const circle = around(clean(pen(shaky(ring(400, 300, 120, 112))))!.points)
  near(circle.w, circle.h, 0.01)
  assert.equal(clean(pen(shaky(ring(400, 300, 200, 90, -6.1))))?.kind, 'oval')
  assert.equal(clean(pen(shaky(path([[100, 100], [420, 108], [412, 300], [106, 292], [104, 112]]))))?.kind, 'box')
  const line = clean(pen(shaky(path([[100, 200], [500, 208]]))))!
  assert.equal(line.kind, 'line'); assert.equal(line.points[0]![1], line.points[1]![1])
  for (const head of [[[330, 250], [398, 302], [340, 345]], [[330, 250], [340, 345], [398, 302]]] as Point[][]) {
    const arrow = clean(pen(shaky(path([[100, 295], [400, 300], ...head]), 2)))!
    assert.equal(arrow.kind, 'arrow'); near(arrow.points[1]![0], 400, 8); assert.equal(arrow.bend, undefined)
  }
})

test('drawings stay drawings', () => {
  for (const [name, p] of Object.entries<Point[]>({
    triangle: path([[100, 300], [250, 100], [400, 300], [100, 300]]), 'check mark': path([[100, 200], [160, 280], [320, 60]]), corner: path([[100, 100], [100, 300], [300, 300]]),
    'figure of eight': Array.from({ length: 81 }, (_, i): Point => { const t = i / 80 * 2 * Math.PI; return [300 + Math.sin(t) * 150, 300 + Math.sin(2 * t) * 80] }),
    wave: Array.from({ length: 91 }, (_, i): Point => [100 + i * 4, 300 + Math.sin(i / 5) * 50]), 'open ring': ring(300, 300, 100, 100, 4.2), dot: ring(300, 300, 5, 5),
  })) assert.equal(clean(pen(p)), undefined, name)
})

test('undo gives back what was drawn, all the way', () => {
  const e = editor()
  stroke(e, shaky(ring(400, 300, 120, 118)), false); e.heldStill()
  assert.equal(e.live?.kind, 'oval'); assert.equal(e.markup.marks.length, 0)
  e.lift()
  assert.deepEqual(kindsOf(e), ['oval']); assert.equal(e.chosen, e.markup.marks[0]!.id)
  e.undo(); assert.deepEqual(kindsOf(e), ['pen']); assert.ok(e.markup.marks[0]!.points.length > 40)
  e.undo(); assert.equal(e.markup.marks.length, 0); assert.equal(e.canUndo, false)
  e.redo(); e.redo(); assert.deepEqual(kindsOf(e), ['oval']); assert.equal(e.canRedo, false)
})

test('one press for everything', () => {
  const e = editor(), m = () => e.markup.marks[0]!
  e.pick('arrow'); stroke(e, [[200, 200], [500, 200]])
  const id = e.chosen!
  // By its middle, it bends. Back to almost straight is straight.
  stroke(e, [[350, 200], [350, 260]]); near(along(m(), 0.5)[1], 260, 1)
  stroke(e, [[350, 260], [350, 204]]); assert.equal(m().bend, undefined)
  stroke(e, [[500, 200], [500, 400]]); assert.deepEqual(m().points[1], [500, 400])
  // Anywhere else on it, it moves. Off it, a new one starts and the tool stays.
  stroke(e, [[260, 240], [270, 260]]); assert.deepEqual(m().points[0], [210, 220])
  stroke(e, [[800, 600], [900, 700]]); assert.equal(e.markup.marks.length, 2); assert.equal(e.tool, 'arrow'); assert.notEqual(e.chosen, id)
  stroke(e, [[100, 800]]); assert.equal(e.chosen, undefined); assert.equal(e.markup.marks.length, 2)
  // Color follows what is chosen, and changes only that.
  e.choose(id); e.color = 'blue'; assert.deepEqual(e.markup.marks.map(m => m.color), ['blue', 'red'])
  e.chooseNext(1); assert.equal(e.color, 'red')
  e.press({ at: [100, 700] }, 8); e.drag([{ at: [300, 700] }]); e.cancel(); assert.equal(e.markup.marks.length, 2); assert.equal(e.isDrawing, false)
})

test('the pen writes over itself', () => {
  const e = editor()
  stroke(e, path([[300, 200], [300, 400]])); stroke(e, path([[300, 260], [360, 260]]))
  assert.equal(e.markup.marks.length, 2); assert.deepEqual(e.markup.marks[0]!.points[0], [300, 200])
  stroke(e, [[300, 380]]); assert.equal(e.chosen, e.markup.marks[0]!.id)
  stroke(e, [[300, 380], [340, 380]]); near(e.markup.marks[0]!.points[0]![0], 340, 0.01)
})

test('numbers close the gap', () => {
  const e = editor(); e.pick('number')
  for (const x of [100, 300, 500]) stroke(e, [[x, 100]])
  e.choose(e.numbers[1]); e.delete(); e.first = 4
  assert.deepEqual(e.markup.marks.map(m => e.nameOf(m)), ['Number 4, top left', 'Number 5, top'])
})

test('words', () => {
  const e = editor(); e.pick('text')
  stroke(e, [[300, 300]]); assert.ok(e.typing); assert.equal(e.markup.marks.length, 0)
  e.type('Too wide'); assert.deepEqual(e.soFar.marks.map(m => m.text), ['Too wide'])
  e.press({ at: [900, 800] }, 8); e.lift()
  assert.equal(e.typing, undefined); assert.deepEqual(e.markup.marks.map(m => m.text), ['Too wide'])
  stroke(e, [middle(boundsOf(e.markup.marks[0]!))]); assert.ok(e.typing)
  e.type('  '); assert.ok(e.escape()); assert.equal(e.markup.marks.length, 0)
  e.undo(); assert.deepEqual(e.markup.marks.map(m => m.text), ['Too wide'])
})

test('crop, and Esc one step at a time', () => {
  const e = editor(); e.pick('arrow'); stroke(e, [[200, 200], [500, 200]]); e.pick('crop')
  stroke(e, [[0, 0], [100.4, 50]]); assert.deepEqual(e.markup.crop, { x: 100, y: 50, w: 1100, h: 850 })
  stroke(e, [[600, 400], [0, 0]]); assert.deepEqual([e.markup.crop?.x, e.markup.crop?.y], [0, 0])
  assert.ok(e.escape()); assert.equal(e.tool, 'arrow'); assert.deepEqual(e.shown, e.area)
  e.undo(); e.undo(); assert.equal(e.markup.crop, undefined); assert.equal(e.escape(), false)
  e.pick('shape'); e.pick('shape'); stroke(e, [[700, 500], [900, 600]]); assert.equal(kindsOf(e).at(-1), 'oval')
  e.pick('shape'); assert.equal(kindsOf(e).at(-1), 'box')
  e.nudge(1, 0); e.nudge(1, 0)
  const x = e.markup.marks.at(-1)!.points[0]![0]
  e.undo(); near(x - e.markup.marks.at(-1)!.points[0]![0], 2 * e.unit, 0.01)
  e.press({ at: [100, 700] }, 8); e.drag([{ at: [300, 800] }]); e.settle(); assert.equal(e.markup.marks.length, 3); assert.equal(e.isDrawing, false)
})

test('nudging at the edge, and a crop', () => {
  const e = editor(); e.pick('arrow'); stroke(e, [[200, 200], [500, 300]])
  for (let i = 0; i < 300; i++) e.nudge(-10, 0)
  near(middle(boundsOf(e.markup.marks[0]!))[0], 0, 0.01)
  e.undo(); assert.equal(e.markup.marks[0]!.points[0]![0], 200); assert.ok(e.canUndo)
  e.undo(); assert.equal(e.markup.marks.length, 0)
  e.pick('number'); stroke(e, [[0, 450]]); e.color = 'blue'
  for (let i = 0; i < 5; i++) e.nudge(-1, 0)
  e.nudge(1, 0); e.nudge(1, 0)
  e.undo(); assert.equal(e.markup.marks[0]!.points[0]![0], 0); assert.equal(e.markup.marks[0]!.color, 'blue')
  e.undo(); assert.equal(e.markup.marks[0]!.color, 'red'); e.undo(); assert.equal(e.canUndo, false)

  const c = editor(1000, 700); c.pick('crop'); stroke(c, [[0, 0], [101, 51]])
  const was = c.markup.crop!
  for (let i = 0; i < 3; i++) c.nudge(-1, 0)
  assert.deepEqual(c.markup.crop, { ...was, x: was.x - 6 })
  for (let i = 0; i < 200; i++) c.nudge(-1, -1)
  assert.deepEqual([c.markup.crop?.x, c.markup.crop?.y], [0, 0])
  c.undo(); assert.deepEqual(c.markup.crop, was)
})

test('something taken over by the system', () => {
  const e = editor()
  stroke(e, [[300, 300], [310, 300]], false); e.interrupt(); assert.equal(e.markup.marks.length, 0)
  stroke(e, path([[300, 300], [420, 300]]), false); e.interrupt(); assert.equal(e.markup.marks.length, 1); assert.equal(e.isDrawing, false)
  e.pick('number'); stroke(e, [[700, 700]]); stroke(e, [[700, 700], [800, 700]], false); e.interrupt()
  assert.equal(e.markup.marks[1]!.points[0]![0], 700)
})

test('marks keep their look at any size, and a drawing grows only at its end', () => {
  for (const size of [{ w: 320, h: 200 }, { w: 8064, h: 6048 }]) near(lineOf(1) * unitFor(size) * Math.min(1, 900 / size.w, 640 / size.h), 4.5, 1)
  const p = Array.from({ length: 400 }, (_, i): Point => [40 + i * 0.8, 150 + Math.sin(i / 20) * 90])
  // A step more changes only the end of it, or drawing on a large picture isn't smooth.
  for (const pressure of [undefined, p.map((_, i) => 0.4 + 0.3 * Math.sin(i / 30))]) {
    const [before, after] = [390, 391].map(n => partsOf({ ...pen(p.slice(0, n)), ...(pressure && { pressure: pressure.slice(0, n) }) }))
    assert.equal(after!.length, 34)
    assert.deepEqual(after!.filter((p, i) => p.d !== before![i]!.d || p.key !== before![i]!.key).map(p => p.key), ['edge16', 'ink16'])
  }
  assert.ok(partsOf({ ...pen([[1.2, 2.7], [9.1, 8.2]]), kind: 'hide' })[1]!.d.startsWith('M1 2H10V9H1Z'))
})

/** Every piece of a draft saved by the first version of the Mac app. If this breaks, someone's marks are lost: change the code, not the text. */
test('reads drafts from the first version, and refuses what it does not know', () => {
  const kept = `{"crop":[[1,2],[30,40]],"marks":[
    {"color":"red","id":"00000000-0000-0000-0000-000000000000","kind":"pen","points":[[1,2],[3.5,4]],"pressure":[0.25,0.5],"unit":1.5,"width":1},
    {"bend":[0,-0.25],"color":"blue","id":"00000000-0000-0000-0000-000000000001","kind":"arrow","points":[[10,20],[90,20]],"unit":1.5,"width":2},
    {"color":"white","id":"00000000-0000-0000-0000-000000000005","kind":"text","points":[[7,8]],"text":"Räder 🏁","unit":1.5,"width":1},
    {"color":"red","id":"00000000-0000-0000-0000-000000000007","kind":"hide","points":[[0,0],[5,5]],"unit":1.5,"width":1}]}`
  const read = readMarkup(kept)
  assert.deepEqual(read.crop, { x: 1, y: 2, w: 30, h: 40 }); assert.deepEqual(read.marks[1]!.bend, [0, -0.25]); assert.equal(read.marks[2]!.text, 'Räder 🏁')
  assert.deepEqual(readMarkup(written(read)), read)
  assert.deepEqual(JSON.parse(written(read)), JSON.parse(kept))
  assert.throws(() => readMarkup(kept.replace('"hide"', '"blur"')))
})

const ids = ['a', 'b', 'c', 'd'], list = (draft: string, old: string[], now: string[], at: number | undefined = 0) => follow(draft, at, old, now).draft
test('numbers get a list', () => {
  const none = (draft: string, now: string[]) => follow(draft, undefined, [], now).draft
  assert.equal(none('', ids.slice(0, 3)), '1. \n2. \n3. ')
  assert.equal(none('Look at **these**', ids.slice(0, 2)), 'Look at **these**\n1. \n2. ')
  assert.equal(none('Look:\n', ids.slice(0, 1)), 'Look:\n1. ')
  assert.equal(list('1. drift\n2. camber', ids.slice(0, 2), ids.slice(0, 3)), '1. drift\n2. camber\n3. ')
  assert.equal(list('1. drift\n2. camber\n\nWhat do you think?', ids.slice(0, 2), ids.slice(0, 3)), '1. drift\n2. camber\n3. \n\nWhat do you think?')
  // Taking a number away keeps its words.
  assert.equal(list('1. drift\n2. \n3. camber', ['a', 'b', 'c'], ['a', 'c']), '1. drift\n2. camber')
  assert.equal(list('1. drift\n2. the *kerb*\n3. camber', ['a', 'b', 'c'], ['a', 'c']), '1. drift\n2. camber\n\nthe *kerb*')
  assert.equal(list('Look:\n1. drift\n2. ', ['a', 'b'], [], 1), 'Look:\ndrift')
  assert.equal(list('1. \n2. ', ['a', 'b'], []), '')
  assert.equal(list('1. drift\n  - more grip\n2. ', ['a', 'b'], ['b']), '1. \n\ndrift\n  - more grip')
  // A list someone wrote for another reason stays as they wrote it.
  const own = '1. milk\n2. eggs'
  assert.equal(list('1. drift\n2. camber\n\n' + own, ['a', 'b'], ['a']), '1. drift\n\ncamber\n\n' + own)
  assert.equal(none(own, ['a', 'b']), own)
  assert.equal(follow(own, undefined, ['a', 'b'], ['a']).draft, own)
  assert.equal(none(own, ['a', 'b', 'c']), own + '\n\n1. \n2. \n3. ')
  assert.equal(list('1. drift\n2. camber', ['a', 'b', 'c'], ['b', 'c']), '1. drift\n2. camber')
})
test('our list is known while someone writes, and is sent only with words in it', () => {
  let draft = '1. \n2. ', at: number | undefined = 0
  const write = (now: string) => { at = after(at!, draft, now); draft = now; return at }
  assert.equal(write('1. d\n2. '), 0); assert.equal(write('1. d\n2. c'), 0); assert.equal(write('Look:\n1. d\n2. c'), 1)
  assert.equal(write('Look:\n1. d\n2. c\n\n1. milk\n2. eggs'), 1)
  // Taken out by hand. The one that is left is theirs.
  assert.equal(write('Look:\n1. milk\n2. eggs'), undefined)
  assert.equal(sent('Look:\n1. \n2. ', 1), 'Look:'); assert.equal(sent('1. \n2. ', 0), ''); assert.equal(sent('1. drift\n2. ', 0), '1. drift\n2. '); assert.equal(sent('1. '), '1. ')
  assert.equal(goOn('Look:\n1. drift\n2. \n3. ', 1), 2)
})
