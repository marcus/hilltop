import { editKey, isActive, threadOf } from './chats'
import * as hilltop from './hilltop'
import { canAnswer, commandFor, left, press, toSend, unsaid, wordsOf, type Given } from './questions'
import { store } from './store.svelte'
import type { AnswerDraft, Message } from './types'

/** Answering the questions in a chat. What isn't sent yet is with the other drafts, so it outlives the window. */
class Questions {
  #last: Promise<void> = Promise.resolve()

  draft(m: Message): AnswerDraft | undefined { return store.answers[editKey(m.chat, m.id)] }
  #put(m: Message, d?: AnswerDraft) {
    const key = editKey(m.chat, m.id)
    if (d && (d.text !== undefined || d.choices || d.closes)) store.answers[key] = d; else delete store.answers[key]
    store.keep()
  }

  write(m: Message, text: string) { if (m.question && wordsOf(m.question, this.draft(m)) !== text) this.#put(m, { ...this.draft(m), text }) }
  /** Opens the field, with your words when there are some. */
  open(m: Message) { if (m.question) this.#put(m, { ...this.draft(m), text: wordsOf(m.question, this.draft(m)) }) }
  cancel(m: Message) { if (m.question && !m.question.closed) this.#put(m, left(m.question, this.draft(m))) }
  discard(m: Message) { this.#put(m) }
  beginClosing(m: Message) { this.#put(m, { text: '', closes: true }) }

  press(m: Message, i: number) { if (m.question && this.#can(m)) this.#put(m, press(m.question, this.draft(m), i)) }
  send(m: Message, thread?: string) {
    const d = this.draft(m), given = m.question && toSend(m.question, d)
    if (given && this.#can(m)) this.#give(m, given, thread, d?.closes)
  }
  pass(m: Message, thread?: string) { if (this.#can(m)) this.#run(m, ['answer', m.chat, m.id, '--local', '--pass'], '', thread) }
  /** It was closed while you were writing. The words stay on the card until you send them in its thread or discard them. */
  ended(m: Message) {
    const d = this.draft(m), now = m.question && unsaid(m.question, d)
    if (d && (d.text !== now?.text || d.choices || d.closes)) this.#put(m, now)
  }
  async sendInThread(m: Message, thread?: string) {
    const d = this.draft(m), c = store.chats.find(c => c.id === m.chat)
    if (!d?.text?.trim() || !c || !isActive(c)) return
    this.#put(m); store.wrong('')
    try { await store.say(c, threadOf(m), d.text.trim(), m.from) } catch (e) {
      if (!this.draft(m)) this.#put(m, d)
      if (store.selection === m.chat) store.wrong(hilltop.problemOf(e).message, thread)
    }
  }

  #can(m: Message) { const c = store.chats.find(c => c.id === m.chat); return !!c && canAnswer(c, m) }
  #give(m: Message, given: Given, thread?: string, closes = false) {
    this.#run(m, commandFor(m, given, closes), given.text, thread, () => this.#put(m))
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
