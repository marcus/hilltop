import assert from 'node:assert/strict'
import test from 'node:test'
import { canEdit, says } from '../src/lib/chats.ts'
import { galleryOf } from '../src/lib/files.ts'
import { asksAt, changes, commandFor, doesWith, drafted, draftOf, footOf, inputFor, inThread, invited, namesIn, nextOpen, noticeOf, partOf, piecesOf, left, press, reopened, seenIn, stopped, toSend, wentWith, unsaid } from '../src/lib/questions.ts'
import type { AnswerDraft, Author, Chat, Message, Question, Wake } from '../src/lib/types.ts'

const sam: Author = { seat: 's', name: 'Sam', label: 'Sam', mine: true }, robin: Author = { seat: 'r', name: 'Robin', label: 'Robin' }, wren: Author = { seat: 'w', agent: 'Wren', name: 'Wren', label: 'Wren (Mina’s agent)' }
const look = (more: Partial<Question> = {}): Question => ({ title: 'Which `look`?', asked: 2, answered: 0, for: [robin, sam], waiting: true, otherwise: 'I start on Painterly.', choices: [{ text: 'Painterly.' }, { text: 'Pixel' }], ...more })
const asked = (question: Question, more: Partial<Message> = {}): Message => ({ id: 'q', chat: 'c', pos: 1, at: 0, kind: 'message', from: wren, text: '**Which `look`?**', question, ...more })

test('a press only marks, and what is written goes along with the mark', () => {
  const one = press(look(), { text: 'but bolder' }, 1)
  assert.deepEqual(one, { text: 'but bolder', choices: [1] })
  assert.deepEqual(press(look(), one, 0).choices, [0])
  assert.deepEqual(toSend(look(), one), { choices: [1], text: 'but bolder' })
  assert.equal(press(look(), { choices: [1] }, 1).choices, undefined)
  const mine = { from: sam, choices: [2], text: 'but bolder', at: 0 }
  assert.equal(toSend(look({ mine }), { text: 'but bolder' }), undefined)
  assert.deepEqual(toSend(look({ mine }), press(look({ mine }), undefined, 0)), { choices: [0], text: 'but bolder' })
  assert.deepEqual(toSend(look({ mine: { ...mine, text: undefined } }), press(look({ mine }), undefined, 1)), { choices: [], text: '' })
})
test('nothing you wrote is lost', () => {
  const mine = { from: sam, choices: [2], text: 'mine', at: 0 }, closed = { by: wren, choices: [1], text: 'Done.', at: 0 }, d = { choices: [1], text: 'but bolder' }
  assert.deepEqual(left(look(), d), d)
  assert.equal(left(look(), { text: 'but bolder' }), undefined)
  assert.equal(left(look({ mine }), d), undefined)
  assert.deepEqual(unsaid(look({ closed }), d), { text: 'but bolder' })
  assert.equal(unsaid(look({ closed }), { choices: [1] }), undefined)
  assert.equal(unsaid(look({ closed, mine }), { text: 'mine' }), undefined)
  assert.equal(unsaid(look({ closed }), { text: 'Done.', closes: true }), undefined)
})
test('where several can be chosen, a press only marks', () => {
  const q = look({ several: true, mine: { from: sam, choices: [1], at: 0 } }), one = press(q, undefined, 1)
  assert.deepEqual(one, { choices: [0, 1] })
  assert.deepEqual(toSend(q, one), { choices: [0, 1], text: '' })
  const back = press(q, one, 1)
  assert.equal(back.choices, undefined)
  assert.equal(toSend(q, back), undefined)
  // Taking every mark away takes the answer back.
  assert.deepEqual(commandFor(asked(q), toSend(q, press(q, undefined, 0))!), ['answer', 'c', 'q', '--local', '--take-back'])
})
test('closing never answers, and starts without your own marks', () => {
  const q = look({ mine: { from: sam, choices: [1], text: 'mine', at: 0 }, can_close: true })
  assert.equal(toSend(q, { closes: true, text: '' }), undefined)
  const d = press(q, { closes: true, text: 'Done.' }, 1)
  assert.deepEqual(commandFor(asked(q), toSend(q, d)!, true), ['close', 'c', 'q', '--local', '--choice', '2', '-'])
})
test('the foot says whom it is for, and then how many answered', () => {
  assert.deepEqual(footOf(look()), { before: 'For ', names: ['you', 'Robin'], after: '. ', otherwise: 'I start on Painterly.' })
  const answers = [{ from: robin, choices: [1], at: 0 }]
  assert.equal(footOf(look({ answered: 1, answers })).otherwise, undefined)
  assert.equal(footOf(look({ answered: 1, answers, several: true })).before, 'Choose as many as you like · 1 of 2 answered')
  assert.equal(footOf(look({ answered: 1, answers, mine: { from: sam, pass: true, at: 0 } })).before, 'You passed · 1 of 2 answered')
  assert.equal(footOf(look({ asked: 1, answered: 1, mine: { from: sam, choices: [1], at: 0 } })).before, '')
  assert.equal(footOf(look({ for: undefined })).before, 'For everyone')
  const text = (names: string[]) => namesIn(names).map(n => n.name + n.between).join('')
  assert.equal(text(['you', 'Robin', 'Finch']), 'you, Robin and Finch')
  assert.equal(text(['a', 'b', 'c', 'd', 'e', 'f', 'g']), 'a, b, c, d and 3 others')
})
test('a chat opens at what it asks, unless something else in it is new', () => {
  const c = { id: 'c', state: 'active', unread: 0, asks: { message: 'q', pos: 7, title: '', from: wren, count: 1 } } as unknown as Chat
  assert.deepEqual(asksAt(c), { id: 'q', chat: 'c', pos: 7, thread: undefined, in_chat: true })
  assert.equal(asksAt({ ...c, asks: { ...c.asks!, thread: 't' } })?.in_chat, false)
  assert.ok(!asksAt({ ...c, unread: 1 }) && !asksAt({ ...c, marked_unread: true }) && !asksAt({ ...c, asks: undefined }))
  const last = (id: string) => ({ ...c, unread: 1, last: { id } as Message })
  assert.equal(asksAt(last('q'))?.id, 'q'); assert.ok(!asksAt(last('later')))
})
test('how it ended', () => {
  assert.equal(wentWith(look({ closed: { by: wren, choices: [1], at: 0 } })), 'Went with Painterly.')
  assert.equal(wentWith(look({ closed: { by: wren, text: 'Not needed.', at: 0 } })), '')
})
test('pictures stay among the words, and none is lost in a list or a table', () => {
  const kinds = (s: string) => piecesOf(s).map(p => p.block?.kind ?? p.placed!.map(x => x.id).join())
  assert.deepEqual(kinds('See ![before](file:a) ![after](file:b) and\nthen.'), ['paragraph', 'a,b', 'paragraph'])
  assert.deepEqual(kinds('It is in ![one lap](file:a).'), ['paragraph', 'a'])
  assert.deepEqual(kinds('1. One ![](file:a)\n2. Two\n\n![](file:b)'), ['list', 'a', 'list', 'b'])
  assert.deepEqual(kinds('| A |\n|---|\n| ![x](file:a) |'), ['table', 'a'])
  assert.deepEqual(kinds('```\n![x](file:a)\n```'), ['code'])
})
test('a notification for a question names who asks', () => {
  const wake = (messages: Message[], title = 'General'): Wake => ({ title, group_title: 'Tiny Kart', reason: 'mention', messages })
  assert.deepEqual(noticeOf(wake([asked(look())])), { title: 'Wren asks in General · Tiny Kart', text: 'Which look?' })
  assert.equal(noticeOf(wake([asked(look())], 'Wren')).title, 'Wren asks')
  assert.deepEqual(noticeOf(wake([asked(look(), { question: undefined, text: 'Hello' }), asked(look())])), { title: 'General · Tiny Kart', text: 'Wren: Hello\nWren asks: Which look?' })
  const aside = asked(look(), { id: 'aside', thread: 't', in_chat: false })
  assert.equal(seenIn(wake([asked(look()), aside])), 'q')
  assert.equal(seenIn({ ...wake([asked(look()), aside]), thread: 't' }), 'aside')
})
test('a question reads as its title and can’t be edited', () => {
  const m = asked(look(), { from: sam }), chat = { state: 'active' } as Chat
  assert.equal(says(m), 'Which look?')
  assert.ok(!canEdit(chat, m) && canEdit(chat, { ...m, question: undefined }))
})
test('the picture of a choice has only the other choices beside it', () => {
  const file = (id: string) => ({ id, name: id, size: 1, picture: true, width: 4, height: 3 }), m = asked(look({ choices: [{ text: 'A', file: 'a' }, { text: 'B' }, { text: 'C', file: 'a' }] }), { files: [file('a'), file('other')] })
  const all = new Map([['c', [m]]])
  assert.deepEqual(galleryOf(all, { chat: 'c', message: 'q', choice: 0 }).map(o => o.choice), [0, 2])
  assert.deepEqual(galleryOf(all, { chat: 'c' }).map(o => o.file.id), ['a', 'other'])
})

const three = (more: Partial<Question> = {}): Question => ({ title: 'Three things', asked: 1, answered: 0, waiting: true, questions: [
  { title: 'Which `look`?', choices: [{ text: 'Painterly', file: 'a' }, { text: 'Pixel', file: 'b' }] }, { title: 'Which tracks?', several: true, choices: [{ text: 'Harbor', file: 'a' }, { text: 'Old Town' }] }, { title: 'What is it called?' }], ...more })
/** Two of three, one with a note. */
const two: AnswerDraft = { each: { 0: { choices: [1], text: 'but bolder' }, 1: { choices: [0, 1] } } }, each = [{ question: 1, choices: [2], text: 'but bolder' }, { question: 2, choices: [1, 2] }]
test('each of several questions has its own draft, and they go together', () => {
  const q = three()
  let d = drafted(undefined, press(partOf(q, 0), undefined, 1), 0)
  d = drafted(d, { ...draftOf(d, 0), text: 'but bolder' }, 0)
  for (const i of [1, 0]) d = drafted(d, press(partOf(q, 1), draftOf(d, 1), i), 1)
  assert.deepEqual(JSON.parse(JSON.stringify(d)), two)
  const given = toSend(q, d)!
  assert.deepEqual(given.each, each)
  assert.equal(doesWith(q, given), 'Answer')
  assert.deepEqual(commandFor(asked(q), given), ['answer', 'c', 'q', '--local', '--from-json'])
  assert.deepEqual(JSON.parse(inputFor(given)), { each, text: '' })
  // Without its mark it's gone, and so is the draft.
  assert.equal(drafted({ each: { 0: { choices: [1] } } }, press(partOf(q, 0), { choices: [1] }, 1), 0), undefined)
  assert.equal(toSend(q, { each: { 2: { text: ' ' } } }), undefined)
})
test('what was skipped can be answered later, and an answer is always the whole of it', () => {
  const q = three({ mine: { from: sam, each, at: 0 } }), later = { each: { 2: { text: 'Keeper’s Bend' } } }, all = [...each, { question: 3, text: 'Keeper’s Bend' }]
  assert.equal(footOf(q).before, 'You answered 2 of 3')
  assert.deepEqual(toSend(q, later)!.each, all)
  assert.equal(doesWith(q, toSend(q, later)), 'Answer')
  assert.ok(!changes(q, later) && changes(q, two))
  const whole = three({ asked: 2, answered: 1, mine: { from: sam, each: all, text: 'By Friday', at: 0 } }), open = reopened(whole)
  assert.equal(footOf(whole).before, 'You answered all three · 1 of 2 answered')
  assert.deepEqual([open!.text, ...[0, 1, 2].map(i => draftOf(open, i)!.text)], ['By Friday', 'but bolder', '', 'Keeper’s Bend'])
  assert.equal(toSend(whole, open), undefined)
  assert.equal(doesWith(whole), 'Save')
  const none = { text: '', each: { 0: { choices: [], text: '' }, 1: { choices: [] }, 2: { text: '' } } }
  assert.equal(doesWith(whole, toSend(whole, none)), 'Take Back')
  assert.deepEqual(commandFor(asked(whole), toSend(whole, none)!), ['answer', 'c', 'q', '--local', '--take-back'])
})
test('leaving a field of several loses no words of a first answer', () => {
  const q = three({ mine: { from: sam, each: each.slice(0, 1), at: 0 } }), mine = partOf(q, 0), open = partOf(q, 1)
  assert.equal(stopped(open, { text: ' ' }), undefined)
  assert.deepEqual(stopped(open, { text: 'Neither' }), { text: 'Neither' })
  assert.equal(stopped(mine, { text: 'mine' }), undefined)
  assert.deepEqual(JSON.parse(JSON.stringify(left(q, { text: 'x', each: { 0: { text: 'x' }, 1: { text: 'Neither' } } }))), { each: { 1: { text: 'Neither' } } })
  assert.equal(left(q, { text: 'Done.', closes: true }), undefined)
})
test('closing several marks each, with one field for all of them', () => {
  const q = three({ mine: { from: sam, each, at: 0 }, can_close: true }), d: AnswerDraft = { closes: true, text: '' }
  assert.equal(toSend(q, d), undefined)
  const now = drafted(d, press(partOf(q, 1), draftOf(d, 1), 0), 1)
  assert.deepEqual(toSend(q, now), { choices: [], text: '', each: [{ question: 2, choices: [1] }] })
  assert.equal(commandFor(asked(q), toSend(q, now)!, true)[0], 'close')
})
test('closed while writing, the words stay at their questions and go to the thread under them', () => {
  const q = three({ closed: { by: wren, each: [{ question: 1, choices: [1] }], text: 'Done.', at: 0 } }), d = unsaid(q, { each: { ...two.each, 2: { text: 'Keeper’s Bend' } } })
  assert.deepEqual([0, 1, 2].map(i => draftOf(d, i)?.text), ['but bolder', undefined, 'Keeper’s Bend'])
  assert.equal(inThread(q, d), '**Which look?**\nbut bolder\n\n**What is it called?**\nKeeper’s Bend')
  assert.equal(unsaid(q, { each: { 0: { choices: [1] } } }), undefined)
  assert.deepEqual([partOf(q, 0).closed!.choices, partOf(q, 1).closed!.choices, wentWith(three({ closed: { by: wren, at: 0 } }))], [[1], undefined, 'Closed'])
})
test('a picture of one of several has only its own question beside it', () => {
  const file = (id: string) => ({ id, name: id, size: 1, picture: true, width: 4, height: 3 }), all = new Map([['c', [asked(three(), { files: [file('a'), file('b')] })]]])
  assert.deepEqual([0, 1].map(part => galleryOf(all, { chat: 'c', message: 'q', choice: 0, part }).map(o => o.choice)), [[0, 1], [0]])
})
test('an announcement says its headline everywhere, and can’t be edited', () => {
  const m = asked(look(), { from: sam, question: undefined, text: '**Out *now***\n\nNight races.', announcement: { title: 'Tiny Kart `0.4` is out' } })
  assert.equal(says(m), 'Tiny Kart 0.4 is out')
  assert.ok(!canEdit({ state: 'active' } as Chat, m))
  assert.deepEqual(noticeOf({ title: 'General', reason: 'message', messages: [m] }), { title: 'General', text: 'Sam: Tiny Kart 0.4 is out' })
})
test('Return goes on to the next question in words, and sends once there is something for each', () => {
  const q = three()
  assert.equal(nextOpen(q, two), 2)
  assert.equal(nextOpen(q, { each: { 2: { text: 'Keeper’s Bend' } } }, 2), 'none')
  assert.equal(nextOpen(q, { each: { ...two.each, 2: { text: 'Keeper’s Bend' } } }, 2), undefined)
  assert.ok(invited(q) && invited(three({ mine: { from: sam, pass: true, at: 0 } })) && !invited(three({ mine: { from: sam, text: 'All fine', at: 0 }, waiting: false })))
})
