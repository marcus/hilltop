import { isActive, isTalk, others } from './chats'
import * as hilltop from './hilltop'
import { iconsOf, idOf } from './icons'
import { store } from './store.svelte'
import type { Chat } from './types'

/** Which ways to add someone are open, and in which chat. */
export interface Adding { chat: string; kind: 'both' | 'invite' | 'agent'; place?: string }
interface Link { id: string; url?: string; pending?: boolean }

/** How people and agents come to a chat: starting one, inviting someone and bringing an agent. */
class People {
  adding = $state.raw<Adding>()
  busy = $state(false)
  /** Why the chat didn't start. */
  problem = $state('')

  begin() {
    this.problem = ''
    const group = store.usualGroup
    if (group) store.beginStartingIn(group.id); else store.beginStarting()
  }

  async start() {
    const name = store.name.trim(), title = store.newTitle.trim()
    if (!name || this.busy) return
    this.busy = true; this.problem = ''
    try {
      await store.introduce(name)
      const c = await hilltop.run<Chat>(['start', '--name=' + name, '--icon', store.usualIcon(), ...(title ? ['--', title] : [])])
      store.newTitle = ''
      await store.enter(c)
    } catch (e) { this.problem = hilltop.problemOf(e).message }
    this.busy = false
  }

  /** Opens Invite Someone or Bring an Agent directly for the open chat. */
  add(kind: 'invite' | 'agent') {
    const c = store.selected
    if (!c || !isActive(c) || c.only_chat) return
    store.show(c.id)
    this.adding = { chat: c.id, kind }
  }

  /** From the list, or from an unlisted chat to its group. */
  invite(chat: string, kind: 'both' | 'invite' | 'agent' = 'both') { store.show(chat); this.adding = { chat, kind } }

  /** Nothing is made until someone asks to copy it. */
  link = (chat: string, everything: boolean, onlyChat: boolean) => hilltop.run<Link>(['invite', chat, '--history', everything ? 'all' : 'now', ...(onlyChat ? ['--only-chat'] : [])])
  prompt = async (chat: string, onlyChat: boolean) => (await hilltop.run<{ prompt: string }>(['prompt', chat, ...(onlyChat ? ['--only-chat'] : [])])).prompt

  #asked = new Set<string>()
  /** Agents join from a command line, which has no pictures to choose from. Yours get one here. */
  giveIcons(chats: Chat[]) {
    for (const c of chats) if (isActive(c)) for (const m of c.members) {
      const key = c.id + idOf(m)
      if (!m.mine || m.icon || this.#asked.has(key)) continue
      this.#asked.add(key)
      // The list hears of it like any other change.
      void hilltop.run(['icon', c.id, iconsOf(c).get(idOf(m))!, ...(m.agent ? ['--as=' + m.agent] : [])]).catch(() => {})
    }
  }
}

/** Nobody but you is here, and nothing has been said. */
export const isEmpty = (c: Chat) => isActive(c) && !others(c).length && !store.messages.get(c.id)?.some(isTalk)

export const people = new People()
