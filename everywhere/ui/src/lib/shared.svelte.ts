import { SvelteMap } from 'svelte/reactivity'
import { sharedIn, titleOfShared, type SharedItem, type SharedKind, sharedKinds } from './shared'
import * as hilltop from './hilltop'
import type { Chat, Message } from './types'

/** `read` is how many messages the items are from. Older ones come before `before`, and there are none without it. */
export interface Part { items: SharedItem[]; read: number; before?: number }
export interface SharedList { version: number; parts: Record<SharedKind, Part> }
type Answer = Record<SharedKind, Message[]>
const page = 60

/** Everything shared in each chat, newest first, as much as has been read. The same as SharedInChat.swift. */
class Shared {
  lists = new SvelteMap<string, SharedList>()
  #reading = new Set<string>()
  #signedOut = 0

  clear() { this.#signedOut++; this.lists.clear() }
  forget(chat: string) { this.lists.delete(chat) }

  kinds(chat: string): SharedKind[] { const l = this.lists.get(chat); return l ? sharedKinds.filter(k => l.parts[k].items.length) : [] }
  title(chat: string) { return titleOfShared(this.kinds(chat)) }

  /** Reads it again when the chat has changed since. */
  async refresh(chat: Chat) {
    const version = chat.changed ?? chat.head
    if (this.#reading.has(chat.id) || this.lists.get(chat.id)?.version === version) return
    this.#reading.add(chat.id)
    const was = this.#signedOut
    try {
      const had = this.lists.get(chat.id), limit = Math.min(Math.max(page, ...Object.values(had?.parts ?? {}).map(p => p.read)), 1000)
      const all = await this.#ask(chat.id, limit), parts = {} as Record<SharedKind, Part>
      for (const kind of sharedKinds) parts[kind] = await this.#part(kind, all[kind], limit, chat.id)
      if (was === this.#signedOut) this.lists.set(chat.id, { version, parts })
    } catch { /* The next change tries again. */ } finally { this.#reading.delete(chat.id) }
  }
  /** On from the oldest one that is listed. */
  async older(kind: SharedKind, chat: string) {
    const part = this.lists.get(chat)?.parts[kind], before = part?.before
    if (!part || before === undefined || this.#reading.has(chat)) return
    this.#reading.add(chat)
    try {
      const more = await this.#part(kind, (await this.#ask(chat, page, kind, before))[kind], page, chat), now = this.lists.get(chat)
      if (now) this.lists.set(chat, { ...now, parts: { ...now.parts, [kind]: { items: [...part.items, ...more.items], read: part.read + more.read, before: more.before } } })
    } catch { /* Scrolling on tries again. */ } finally { this.#reading.delete(chat) }
  }
  #ask(chat: string, limit: number, kind?: SharedKind, before?: number) {
    return hilltop.run<Answer>(['shared', chat, '--local', '--limit', String(limit), ...(kind ? ['--kind', kind] : []), ...(before !== undefined ? ['--before', String(before)] : [])])
  }
  /** The command finds what looks like a link, and some of it is code. So it reads on until there is something to show. */
  async #part(kind: SharedKind, messages: Message[], limit: number, chat: string): Promise<Part> {
    const out: Part = { items: [], read: 0 }
    for (;;) {
      out.items.push(...sharedIn(kind, messages)); out.read += messages.length
      out.before = messages.length < limit ? undefined : messages.at(-1)?.pos
      if (out.items.length || out.before === undefined) return out
      limit = page
      messages = (await this.#ask(chat, limit, kind, out.before))[kind]
    }
  }
}
export const shared = new Shared()
