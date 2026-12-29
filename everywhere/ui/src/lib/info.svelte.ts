import { SvelteMap } from 'svelte/reactivity'
import { isActive, isUnread } from './chats'
import { canAddChat, canStartIn, chatsInGroup, isGeneral, isOpenChat } from './groups'
import * as hilltop from './hilltop'
import { Revision } from './live'
import { people } from './people.svelte'
import { phone } from './phone'
import { store, type Item } from './store.svelte'
import type { Attention, Chat, ChatGroup, Member, Open } from './types'

/** Chat Info, and what can be done to a chat or group from it and from the list. */
class Info {
  #open = $state(false)
  /** One panel at a time. A thread takes the place of this one. */
  showing = $derived(this.#open && !store.thread)
  /** On a phone it comes up over the list too, about a chat you didn't go into. */
  of = $state<{ chat: string; group: boolean }>()
  /** Showing the group's own page inside the panel. */
  showsGroup = $state(false)
  /** The keyboard should go into the panel. */
  asked = $state(false)
  /** The invitations still open in each chat or group, and what you're told about. */
  links = new SvelteMap<string, Open[]>()
  attention = new SvelteMap<string, Attention>()
  #linksRev = new Map<string, Revision>()
  #rev(id: string) { let r = this.#linksRev.get(id); if (!r) this.#linksRev.set(id, r = new Revision()); return r }

  open(byKeyboard = false) { store.closeThread(); this.#open = true; this.showsGroup = false; this.asked = byKeyboard }
  #over(chat: string, group = false) { people.adding = undefined; this.showsGroup = group; this.of = { chat, group } }
  openGroup(groupId: string, byKeyboard = false) {
    const g = store.group(groupId)
    if (!g) return
    const first = () => (g.general ? store.chat(g.general) : undefined) ?? chatsInGroup(store.chats, g, store.looking)[0]
    if (phone) { const c = first(); if (c) this.#over(c.id, true); return }
    if (store.selected?.group !== groupId) {
      const c = first()
      if (!c) return
      store.show(c.id)
    }
    // In a narrow window the list is all there is, also when that chat is the one behind it.
    store.listing = false
    store.closeThread(); people.adding = undefined; this.#open = true; this.showsGroup = true; this.asked = byKeyboard
    void this.refreshLinks(groupId)
  }
  close() { this.#open = false; this.showsGroup = false; this.of = undefined }
  toggle(byKeyboard = false) { if (this.showing) this.close(); else this.open(byKeyboard) }

  /** What the chats in the list don't say. */
  async refresh(id: string) {
    await Promise.all([
      this.refreshLinks(id),
      this.attend(id),
    ])
  }
  async refreshLinks(id: string) {
    const rev = this.#rev(id); rev.touch(); const at = rev.start()
    await hilltop.run<Open[] | null>(['links', id, '--local']).then(all => {
      if (rev.isFresh(at)) this.links.set(id, (all ?? []).filter(l => l.state === 'open'))
    }).catch(() => {})
  }
  async attend(id: string, ...change: string[]) {
    try { this.attention.set(id, await hilltop.run<Attention>(['wake', id, ...change])) } catch (e) { if (change.length) store.problem = hilltop.problemOf(e).message }
  }
  async revoke(id: string, link: Open) {
    this.#rev(id).touch()
    try { await hilltop.run(['revoke', id, link.id]) } catch (e) { store.problem = hilltop.problemOf(e).message }
    await this.refreshLinks(id)
  }

  async rename(c: Chat, title: string) {
    if (!title.trim() || title === savedTitle(c)) { delete store.names[c.id]; store.keep(); return }
    if (await store.act(['rename', c.id, '--', title]) && store.names[c.id] === title) { delete store.names[c.id]; store.keep() }
  }
  async remove(c: Chat, m: Member) {
    const ok = await store.act(m.mine && m.agent ? ['dismiss', c.id, '--agent=' + m.agent] : ['remove', c.id, m.seat])
    if (ok && m.mine && m.agent) void store.refreshAgents()
    return ok
  }
  leave(c: Chat) { if (c.id === (this.of?.chat ?? store.selection)) this.close(); return store.act(['leave', c.id]) }

  /** What you can do to a chat from the list. Only Chat Info and Invite go to it. */
  choices(c: Chat, byKeyboard: boolean): Item[] {
    if (isOpenChat(c)) return [
      { name: 'Join', go: () => { store.show(c.id); void store.joinOpen() } },
      { name: 'Chat Info', go: () => { store.show(c.id); this.open(byKeyboard) } },
    ]
    const active = isActive(c), here = c.id === store.selection, key = (k: string) => here ? k : undefined
    const general = isGeneral(c, store.groupOf(c))
    return [
      ...(active || c.pinned_at ? [{ name: c.pinned_at ? 'Unpin' : 'Pin', go: () => this.pin(c) }] : []),
      ...(active ? [{ name: isUnread(c) ? 'Mark as Read' : 'Mark as Unread', key: key('Ctrl Shift R'), go: () => store.toggle(c) }] : []),
      { name: 'Chat Info', key: key('Ctrl Alt I'), go: () => { if (phone) { this.#over(c.id); return } store.show(c.id); this.open(byKeyboard) } },
      ...(active && !c.only_chat ? [{ name: 'Invite', key: key('Ctrl Shift I'), go: () => people.invite(c.id) }] : []),
      ...(canAddChat(c) ? [{ name: 'Add a Chat', go: () => store.beginStartingIn(c.id) }] : []),
      ...(!general ? [active ? { name: 'Leave Chat', line: true, alert: true, go: () => void this.leave(c) } : { name: 'Delete Chat', line: true, alert: true, go: () => void store.forget(c.id) }] : []),
    ]
  }
  /** What you can do to a group from its heading or collapsed tile. */
  groupChoices(g: ChatGroup, byKeyboard: boolean): Item[] {
    const active = isActive(g)
    return [
      ...(active ? [
        ...(canStartIn(g) ? [{ name: 'New Chat', go: () => store.beginStartingIn(g.id) }] : []),
        { name: 'Browse Chats', go: () => store.browse(g.id) },
        ...(g.general && !g.only_chat ? [{ name: 'Invite', go: () => people.invite(g.general!) }] : []),
      ] : []),
      { name: 'Group Info', line: active, go: () => this.openGroup(g.id, byKeyboard) },
      ...(active || g.pinned_at ? [{ name: g.pinned_at ? 'Unpin Group' : 'Pin Group', go: () => void store.pinGroup(g.id, !g.pinned_at) }] : []),
      active
        ? { name: 'Leave Group', line: true, alert: true, go: () => { store.leavingGroup = g } }
        : { name: 'Delete Group', line: true, alert: true, go: () => void store.forgetGroup(g.id) },
    ]
  }
  pin(c: Chat) { void store.act([c.pinned_at ? 'unpin' : 'pin', c.id]) }
}

export const savedTitle = (c: Chat) => c.automatic_title ? '' : c.title

export const info = new Info()
