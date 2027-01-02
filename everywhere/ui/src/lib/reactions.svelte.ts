import { canReact, placeOf } from './chats'
import * as hilltop from './hilltop'
import { store } from './store.svelte'
import { isPicture } from './files'
import type { Attachment, Chat, Message, Reaction } from './types'

/** The row of emoji beside a message, or all of them. */
export interface Asking { chat: string; message: string; thread?: string; all: boolean }

export interface Making { file: Attachment; message: Message }
export const choice = (r: Reaction) => r.art ? ':' + r.art : r.emoji

class Reactions {
  making = $state.raw<Making>()
  canMake(file: Attachment, message: Message) {
    const c = store.selected
    return c && c.id === message.chat && isPicture(file) && !file.gone && !message.local && canReact(c, message)
  }

  async add({ message }: Making, name: string, picture: string) {
    await this.#last
    store.reactingTo = message.id
    const m = await hilltop.run<Message>(['react', message.chat, message.id, '--local', '--picture=' + picture, '--', name])
    // The listener also brings the new picker to the other chats in the group.
    const c = await hilltop.run<Chat>(['chat', message.chat, '--local']).catch(() => undefined)
    if (c) store.take(c)
    if (store.reactingTo === m.id) store.replace(m)
  }

  asking = $state.raw<Asking>()
  /** The button it opens from. */
  anchor = $state.raw<HTMLElement>()
  /** The one that was just picked, and where it was. */
  #thrown: { message: string; thread?: string; emoji: string; x: number; y: number; at: number } | undefined
  #last: Promise<void> = Promise.resolve()

  ask(message: Message, thread?: string, all = false) { this.asking = { chat: message.chat, message: message.id, thread, all } }
  isFor(message: Message, thread?: string) { const a = this.asking; return a?.message === message.id && a.thread === thread }
  close() { this.asking = undefined; this.anchor = undefined }
  /** After a longer wait nobody remembers where it was. */
  caught(message: Message, thread: string | undefined, emoji: string) {
    const t = this.#thrown
    if (t?.message !== message.id || t.thread !== thread || t.emoji !== emoji || performance.now() - t.at > 1000) return
    this.#thrown = undefined
    return t
  }
  /** One was chosen. The message may be gone by then, or the chat left. */
  chose(emoji: string, on?: Element | null) {
    const a = this.asking, r = on?.getBoundingClientRect()
    this.close()
    const m = a && a.chat === store.selection && store.messages.get(placeOf(a.chat, a.thread))?.find(m => m.id === a.message)
    if (m && r) this.#thrown = { message: m.id, thread: a.thread, emoji, x: r.left + r.width / 2, y: r.top + r.height / 2, at: performance.now() }
    if (m) this.react(emoji, m, a.thread)
  }
  /** Puts an emoji on a message as you, or takes yours off. What goes wrong shows where you did it. */
  react(emoji: string, message: Message, thread?: string, remove = false) {
    const c = store.chats.find(c => c.id === message.chat)
    if (!c || !canReact(c, message)) return
    store.wrong('')
    // One after another, so that the last answer is the latest.
    this.#last = this.#last.then(async () => {
      store.reactingTo = message.id
      try {
        const m = await hilltop.run<Message>(['react', c.id, message.id, '--local', ...(remove ? ['--remove'] : []), '--', emoji])
        // What is heard can be faster, and then it's newer than this answer.
        if (store.reactingTo === m.id) store.replace(m)
      } catch (e) { if (store.selection === c.id) store.wrong(hilltop.problemOf(e).message, thread) }
    })
  }
  toggle(one: Reaction, message: Message, thread?: string) { this.react(choice(one), message, thread, one.mine) }

  /** The last ones chosen from all of them, and the color of skin they were in. */
  used(emoji: string) { store.emoji = [emoji, ...store.emoji.filter(e => e !== emoji)].slice(0, 16); store.keep() }
}
export const reactions = new Reactions()
