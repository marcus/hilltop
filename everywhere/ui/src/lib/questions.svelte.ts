import { editKey, placeOf, threadOf } from './chats'
import * as hilltop from './hilltop'
import { canAnswer, commandFor, press, toSend, type Given } from './questions'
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

  write(m: Message, text: string) { if (this.draft(m)?.text !== text) this.#put(m, { ...this.draft(m), text }) }
  /** Opens the field, with your words when there are some. */
  open(m: Message) { this.#put(m, { ...this.draft(m), text: m.question?.mine?.text ?? '' }) }
  /** Closes the field. Marks stay. */
  cancel(m: Message) { const d = this.draft(m); this.#put(m, d?.closes ? undefined : { ...d, text: undefined }) }
  beginClosing(m: Message) { this.#put(m, { text: '', closes: true }) }

  press(m: Message, i: number, thread?: string) {
    if (!m.question || !this.#can(m)) return
    const { draft, given } = press(m.question, this.draft(m), i)
    if (given) this.#give(m, given, thread, draft); else this.#put(m, draft)
  }
  send(m: Message, thread?: string) {
    const d = this.draft(m), given = m.question && toSend(m.question, d)
    if (given && this.#can(m)) this.#give(m, given, thread, undefined, d?.closes)
  }
  pass(m: Message, thread?: string) { if (this.#can(m)) this.#run(m, ['answer', m.chat, m.id, '--local', '--pass'], '', thread) }
  /** It was closed while you were writing. The words wait in its thread, where they can still be said. */
  ended(m: Message) {
    const d = this.draft(m)
    if (!d) return
    this.#put(m)
    const place = placeOf(m.chat, threadOf(m))
    if (d.text?.trim() && !d.closes && d.text !== m.question?.mine?.text) store.write(place, [store.drafts[place] ?? '', d.text].filter(Boolean).join('\n'))
  }

  #can(m: Message) { const c = store.chats.find(c => c.id === m.chat); return !!c && canAnswer(c, m) }
  #give(m: Message, given: Given, thread?: string, left?: AnswerDraft, closes = false) {
    this.#run(m, commandFor(m, given, closes), given.text, thread, () => this.#put(m, left))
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
