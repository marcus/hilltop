import { SvelteMap } from 'svelte/reactivity'
import { isOpenChat } from './groups'
import { decisionsIn, sharedIn, titleOfShared, type Decision, type SharedItem, type SharedKind, type SharedPage, sharedKinds } from './shared'
import * as hilltop from './hilltop'
import type { Chat, Message } from './types'

/** `read` is how many messages the items are from. Older ones come before `before`, and there are none without it. */
interface Part<T> { items: T[]; read: number; before?: number }
type Parts = Record<SharedKind, Part<SharedItem>> & { decisions: Part<Decision> }
type Answer = Record<SharedKind, Message[]> & { decisions: Decision[] }
const page = 60

/** Everything shared in each chat, newest first, as much as has been read. The same as SharedInChat.swift. */
class Shared {
  lists = new SvelteMap<string, { version: number; parts: Parts }>()
  #reading = new Map<string, { version: number }>()

  clear() { this.#reading.clear(); this.lists.clear() }
  forget(chat: string) { this.#reading.delete(chat); this.lists.delete(chat) }

  kinds(chat: string): SharedKind[] { const l = this.lists.get(chat); return l ? sharedKinds.filter(k => l.parts[k].items.length) : [] }
  title(chat: string) { return titleOfShared(this.kinds(chat)) }

  /** A change, including a close or deletion, takes precedence over a page still on its way. */
  async refresh(chat: Chat) {
    const version = chat.changed ?? chat.head, had = this.lists.get(chat.id)
    if (had?.version === version || this.#reading.get(chat.id)?.version === version) return
    const reading = { version }
    this.#reading.set(chat.id, reading)
    try {
      const limit = Math.min(Math.max(page, ...Object.values(had?.parts ?? {}).map(p => p.read)), 1000)
      const all = await this.#ask(chat, limit), parts = { decisions: decisionsIn(all.decisions, limit) } as Parts
      for (const kind of sharedKinds) parts[kind] = await this.#part(kind, all[kind], limit, chat)
      if (this.#reading.get(chat.id) === reading) this.lists.set(chat.id, { version, parts })
    } catch { /* The next change tries again. */ } finally { if (this.#reading.get(chat.id) === reading) this.#reading.delete(chat.id) }
  }
  /** On from the oldest one that is listed. */
  async older(kind: SharedPage, chat: Chat) {
    const list = this.lists.get(chat.id), part = list?.parts[kind], before = part?.before
    if (!list || !part || before === undefined || this.#reading.has(chat.id)) return
    this.#reading.set(chat.id, list)
    try {
      const all = await this.#ask(chat, page, kind, before)
      const more = kind === 'decisions' ? decisionsIn(all.decisions, page) : await this.#part(kind, all[kind], page, chat)
      if (this.#reading.get(chat.id) === list) this.lists.set(chat.id, { ...list, parts: { ...list.parts, [kind]: { items: [...part.items, ...more.items], read: part.read + more.read, before: more.before } } })
    } catch { /* Scrolling on tries again. */ } finally { if (this.#reading.get(chat.id) === list) this.#reading.delete(chat.id) }
  }
  #ask(chat: Chat, limit: number, kind?: SharedPage, before?: number) {
    return hilltop.run<Answer>(['shared', chat.id, ...(isOpenChat(chat) ? [] : ['--local']), '--limit', String(limit), ...(kind ? ['--kind', kind] : []), ...(before !== undefined ? ['--before', String(before)] : [])])
  }
  /** The command finds what looks like a link, and some of it is code. So it reads on until there is something to show. */
  async #part(kind: SharedKind, messages: Message[], limit: number, chat: Chat): Promise<Part<SharedItem>> {
    const out: Part<SharedItem> = { items: [], read: 0 }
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
