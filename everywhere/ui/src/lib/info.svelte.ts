import { SvelteMap } from 'svelte/reactivity'
import { isActive, isUnread } from './chats'
import * as hilltop from './hilltop'
import { people } from './people.svelte'
import { store, type Item } from './store.svelte'
import type { Attention, Chat, Member, Open } from './types'

/** Chat Info, and what can be done to a chat from it and from the list. */
class Info {
  #open = $state(false)
  /** One panel at a time. A thread takes the place of this one. */
  showing = $derived(this.#open && !store.thread)
  /** The keyboard should go into the panel. */
  asked = $state(false)
  /** The invitations still open in each chat, and what you're told about. */
  links = new SvelteMap<string, Open[]>()
  attention = new SvelteMap<string, Attention>()

  open(byKeyboard = false) { store.closeThread(); this.#open = true; this.asked = byKeyboard }
  close() { this.#open = false }
  toggle(byKeyboard = false) { if (this.showing) this.close(); else this.open(byKeyboard) }

  /** What the chats in the list don't say. */
  async refresh(id: string) {
    await Promise.all([
      hilltop.run<Open[] | null>(['links', id, '--local']).then(all => this.links.set(id, (all ?? []).filter(l => l.state === 'open'))).catch(() => {}),
      this.attend(id),
    ])
  }
  async attend(id: string, ...change: string[]) {
    try { this.attention.set(id, await hilltop.run<Attention>(['wake', id, ...change])) } catch (e) { if (change.length) store.problem = hilltop.problemOf(e).message }
  }
  async revoke(id: string, link: Open) {
    try { await hilltop.run(['revoke', id, link.id]) } catch (e) { store.problem = hilltop.problemOf(e).message }
    await this.refresh(id)
  }

  async rename(c: Chat, title: string) {
    if (!title.trim() || title === savedTitle(c)) { delete store.names[c.id]; store.keep(); return }
    if (await store.act(['rename', c.id, '--', title]) && store.names[c.id] === title) { delete store.names[c.id]; store.keep() }
  }
  remove(c: Chat, m: Member) { return store.act(m.mine && m.agent ? ['dismiss', c.id, '--agent=' + m.agent] : ['remove', c.id, m.seat]) }
  leave(c: Chat) { if (c.id === store.selection) this.close(); return store.act(['leave', c.id]) }

  /** What you can do to a chat from the list. Only Chat Info and Invite go to it. */
  choices(c: Chat, byKeyboard: boolean): Item[] {
    const active = isActive(c), here = c.id === store.selection, key = (k: string) => here ? k : undefined
    return [
      { name: c.pinned_at ? 'Unpin' : 'Pin', go: () => this.pin(c) },
      ...(active ? [{ name: isUnread(c) ? 'Mark as Read' : 'Mark as Unread', key: key('Ctrl Shift M'), go: () => store.toggle(c) }] : []),
      { name: 'Chat Info', key: key('Ctrl Alt I'), go: () => { store.show(c.id); this.open(byKeyboard) } },
      ...(active ? [{ name: 'Invite', key: key('Ctrl Shift I'), go: () => people.invite(c.id) }] : []),
      active ? { name: 'Leave Chat', line: true, alert: true, go: () => void this.leave(c) } : { name: 'Delete Chat', line: true, alert: true, go: () => void store.forget(c.id) },
    ]
  }
  pin(c: Chat) { void store.act([c.pinned_at ? 'unpin' : 'pin', c.id]) }
}

export const savedTitle = (c: Chat) => c.automatic_title ? '' : c.title

export const info = new Info()
