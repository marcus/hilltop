import { editKey, isActive, threadOf } from './chats'
import * as hilltop from './hilltop'
import { canAnswer, commandFor, drafted, draftOf, inputFor, inThread, left, partOf, press, reopened, stopped, toSend, unsaid, wordsOf, type Given } from './questions'
import { store } from './store.svelte'
import type { AnswerDraft, Message } from './types'

/** Answering the questions in a chat. What isn't sent yet is with the other drafts, so it outlives the window. `part` is one of several on a card. */
class Questions {
  #last: Promise<void> = Promise.resolve()

  draft(m: Message, part?: number): AnswerDraft | undefined { return draftOf(store.answers[editKey(m.chat, m.id)], part) }
  #put(m: Message, d?: AnswerDraft, part?: number) {
    const key = editKey(m.chat, m.id), now = drafted(store.answers[key], d, part)
    if (now) store.answers[key] = now; else delete store.answers[key]
    store.keep()
  }

  write(m: Message, text: string, part?: number) { if (m.question && wordsOf(partOf(m.question, part), this.draft(m, part)) !== text) this.#put(m, { ...this.draft(m, part), text }, part) }
  /** Opens the field, with your words when there are some. */
  open(m: Message, part?: number) { if (m.question) this.#put(m, { ...this.draft(m, part), text: wordsOf(partOf(m.question, part), this.draft(m, part)) }, part) }
  /** Opens the fields of everything you answered on a card with several. */
  reopen(m: Message) { if (m.question) this.#put(m, reopened(m.question, this.draft(m))) }
  /** Leaves the field of one of several, or the one about all of them. */
  stop(m: Message, part?: number) { if (m.question && !m.question.closed) this.#put(m, part === undefined ? { ...this.draft(m), text: undefined } : stopped(partOf(m.question, part), this.draft(m, part)), part) }
  cancel(m: Message) { if (m.question && !m.question.closed) this.#put(m, left(m.question, this.draft(m))) }
  discard(m: Message) { this.#put(m) }
  beginClosing(m: Message) { this.#put(m, { text: '', closes: true }) }

  press(m: Message, i: number, part?: number) { if (m.question && this.#can(m)) this.#put(m, press(partOf(m.question, part), this.draft(m, part), i), part) }
  send(m: Message, thread?: string) {
    const d = this.draft(m), given = m.question && toSend(m.question, d)
    if (given && this.#can(m)) this.#give(m, given, thread, d?.closes)
  }
  pass(m: Message, thread?: string) { if (this.#can(m)) this.#run(m, ['answer', m.chat, m.id, '--local', '--pass'], '', thread) }
  /** It was closed while you were writing. The words stay on the card until you send them in its thread or discard them. */
  ended(m: Message) {
    const d = this.draft(m), now = m.question && unsaid(m.question, d)
    if (d && (d.text !== now?.text || d.choices || d.closes || d.each)) this.#put(m, now)
  }
  async sendInThread(m: Message, thread?: string) {
    const d = this.draft(m), c = store.chats.find(c => c.id === m.chat)
    const words = m.question?.questions ? inThread(m.question, d) : d?.text?.trim()
    if (!words || !c || !isActive(c)) return
    this.#put(m); store.wrong('')
    try { await store.say(c, threadOf(m), words, m.from) } catch (e) {
      if (!this.draft(m)) this.#put(m, d)
      if (store.selection === m.chat) store.wrong(hilltop.problemOf(e).message, thread)
    }
  }

  #can(m: Message) { const c = store.chats.find(c => c.id === m.chat); return !!c && canAnswer(c, m) }
  #give(m: Message, given: Given, thread?: string, closes = false) {
    this.#run(m, commandFor(m, given, closes), inputFor(given), thread, () => this.#put(m))
  }
  /** One after another, so that the last answer is the latest. Nothing you wrote goes before the command has it. */
  #run(m: Message, args: string[], input: string, thread?: string, done = () => {}) {
    store.wrong('')
    this.#last = this.#last.then(async () => {
      store.reactingTo = m.id
      try {
        const now = await hilltop.run<Message>(args, input)
        done()
        // What is heard can be faster, and then it's newer than this answer.
        if (store.reactingTo === now.id) store.replace(now)
      } catch (e) { if (store.selection === m.chat) store.wrong(hilltop.problemOf(e).message, thread) }
    })
  }
}
export const questions = new Questions()
