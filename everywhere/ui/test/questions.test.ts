import assert from 'node:assert/strict'
import test from 'node:test'
import { canEdit, says } from '../src/lib/chats.ts'
import { galleryOf } from '../src/lib/files.ts'
import { asksAt, commandFor, footOf, namesIn, noticeOf, piecesOf, left, press, seenIn, toSend, wentWith, unsaid } from '../src/lib/questions.ts'
import type { Author, Chat, Message, Question, Wake } from '../src/lib/types.ts'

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
test('a chat opens at what it asks, unless something in it is new', () => {
  const c = { id: 'c', state: 'active', unread: 0, asks: { message: 'q', pos: 7, title: '', from: wren, count: 1 } } as unknown as Chat
  assert.deepEqual(asksAt(c), { id: 'q', chat: 'c', pos: 7, thread: undefined, in_chat: true })
  assert.equal(asksAt({ ...c, asks: { ...c.asks!, thread: 't' } })?.in_chat, false)
  assert.ok(!asksAt({ ...c, unread: 1 }) && !asksAt({ ...c, marked_unread: true }) && !asksAt({ ...c, asks: undefined }))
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
