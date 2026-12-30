import { SvelteMap } from 'svelte/reactivity'
import { isActive, isUnread } from './chats'
import { chatsInGroup, isGeneral, isOpenChat } from './groups'
import * as hilltop from './hilltop'
import { Revision } from './live'
import { phone } from './phone'
import type { SharedKind } from './shared'
import { store, type Item } from './store.svelte'
import type { Attention, Chat, ChatGroup, Member, Open } from './types'

/** The panel beside a chat, with Chat Info or the page of its group, and what can be done to a chat or group from there and from the list. */
class Info {
  #open = $state(false)
  /** One panel at a time. A thread takes the place of this one. */
  showing = $derived(this.#open && !store.thread)
  /** On a phone it comes up over the list too, about a chat you didn't go into. */
  of = $state<string>()
  /** What is in it, over what Back goes to. */
  #pages = $state.raw<('chat' | 'group')[]>(['chat'])
  showsGroup = $derived(this.#pages.at(-1) === 'group')
  /** There is something to go back to. */
  inside = $derived(this.#pages.length > 1)
  /** What was shared, which takes the place of everything else in Chat Info. */
  shared = $state<SharedKind>()
  /** The keyboard should go into the panel. */
  asked = $state(false)
  /** Why not everyone could be asked into a group that has just started. */
  problem = $state('')
  /** The invitations still open in each chat or group, and what you're told about. */
  links = new SvelteMap<string, Open[]>()
  attention = new SvelteMap<string, Attention>()
  #linksRev = new Map<string, Revision>()
  #rev(id: string) { let r = this.#linksRev.get(id); if (!r) this.#linksRev.set(id, r = new Revision()); return r }

  #show(page: 'chat' | 'group') { this.#pages = [page]; this.shared = undefined; this.problem = '' }
  open(byKeyboard = false) { store.closeThread(); this.#open = true; this.#show('chat'); this.asked = byKeyboard }
  #over(chat: string, page: 'chat' | 'group') { this.#show(page); this.of = chat }
  openGroup(id: string, byKeyboard = false) {
    const g = store.group(id)
    if (!g) return
    const first = () => (g.general ? store.chat(g.general) : undefined) ?? chatsInGroup(store.chats, g, store.looking)[0], isHere = store.groupOf(store.selected)?.id === id
    if (phone && (store.listing || !isHere)) { const c = first(); if (c) this.#over(c.id, 'group'); return }
    if (!isHere) {
      const c = first()
      if (!c) return
      store.show(c.id)
    }
    // In a narrow window the list is all there is, also when that chat is the one behind it.
    store.listing = false
    store.closeThread(); this.#open = true; this.#show('group'); this.asked = byKeyboard
  }
  close() { this.#open = false; this.#show('chat'); this.of = undefined }
  toggle(byKeyboard = false) { if (this.showing && !this.showsGroup) this.close(); else this.open(byKeyboard) }
  toggleGroup(id: string, byKeyboard = false) { if (this.showing && this.showsGroup) this.close(); else this.openGroup(id, byKeyboard) }
  /** From one page to the other, and back if that is where you came from. */
  go(page: 'chat' | 'group') { this.#pages = this.#pages.at(-2) === page ? this.#pages.slice(0, -1) : [...this.#pages, page]; this.shared = undefined; this.problem = '' }
  /** False when there is nothing to go back to. */
  back(): boolean {
    if (this.shared) this.shared = undefined
    else if (this.inside) this.#pages = this.#pages.slice(0, -1)
    else return false
    return true
  }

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
  leave(c: Chat) { if (c.id === (this.of ?? store.selection)) this.close(); return store.act(['leave', c.id]) }

  /** Read or unread, and Chat Info, for a chat in the list. */
  #ofChat(c: Chat, byKeyboard: boolean): Item[] {
    const here = c.id === store.selection, key = (k: string) => here ? k : undefined
    return [
      ...(isActive(c) ? [{ name: isUnread(c) ? 'Mark as Read' : 'Mark as Unread', key: key('Ctrl Shift R'), go: () => store.toggle(c) }] : []),
      { name: 'Chat Info', key: key('Ctrl Alt I'), go: () => { if (phone) { this.#over(c.id, 'chat'); return } store.show(c.id); this.open(byKeyboard) } },
    ]
  }
  /** What you can do to a chat from the list. Only Chat Info goes to it. */
  choices(c: Chat, byKeyboard: boolean): Item[] {
    const g = store.groupOf(c)
    if (g?.alone) return this.groupChoices(g, byKeyboard)
    if (isOpenChat(c)) return [
      { name: 'Join', go: () => { store.show(c.id); void store.joinOpen() } },
      { name: 'Chat Info', go: () => { store.show(c.id); this.open(byKeyboard) } },
    ]
    const active = isActive(c)
    return [
      ...(active || c.pinned_at ? [{ name: c.pinned_at ? 'Unpin' : 'Pin', go: () => this.pin(c) }] : []),
      ...this.#ofChat(c, byKeyboard),
      ...(active ? [{ name: 'Add People', key: c.id === store.selection ? 'Ctrl Shift I' : undefined, go: () => store.addTo(c) }] : []),
      ...(!isGeneral(c, g) ? [active ? { name: 'Leave Chat', line: true, alert: true, go: () => void this.leave(c) } : { name: 'Delete Chat', line: true, alert: true, go: () => void store.forget(c.id) }] : []),
    ]
  }
  /** What the plus beside a group adds to it. */
  additions(g: ChatGroup): Item[] {
    return [{ name: 'Add People', go: () => store.add(g.id) }, { name: 'New Chat', go: () => store.beginStartingIn(g.id) }]
  }
  /** How a group stands in the list. */
  placing(g: ChatGroup): Item[] {
    const folded = store.folded.has(g.id)
    return [
      ...(isActive(g) || g.pinned_at ? [{ name: g.pinned_at ? 'Unpin Group' : 'Pin Group', go: () => void store.pinGroup(g.id, !g.pinned_at) }] : []),
      ...(!store.only(g) ? [{ name: folded ? 'Show Chats' : 'Hide Chats', go: () => store.toggleGroup(g) }] : []),
    ]
  }
  /** What you can do to a group from its line or its tile. One with a single chat stands for that chat too. */
  groupChoices(g: ChatGroup, byKeyboard: boolean): Item[] {
    const active = isActive(g), only = store.only(g)
    return [
      ...(active ? this.additions(g) : []),
      ...(active && !only ? [{ name: 'Browse Chats', go: () => store.browse(g.id) }] : []),
      { name: 'Group Info', line: active, go: () => this.openGroup(g.id, byKeyboard) },
      ...(only ? this.#ofChat(only, byKeyboard).reverse() : []),
      ...this.placing(g),
      active
        ? { name: 'Leave Group', line: true, alert: true, go: () => { store.leavingGroup = g } }
        : { name: 'Delete Group', line: true, alert: true, go: () => void store.forgetGroup(g.id) },
    ]
  }
  pin(c: Chat) { void store.act([c.pinned_at ? 'unpin' : 'pin', c.id]) }
}

export const savedTitle = (c: Chat) => c.automatic_title ? '' : c.title

export const info = new Info()
