import type { Tick } from '../screens/TickRows.svelte'
import { isActive, isTalk, notListening, others, whose } from './chats'
import * as hilltop from './hilltop'
import { aloneID, emptyNewGroup, memberAddress, myAgentId, type Known } from './groups'
import { faceOf, iconsOf, idOf, pick } from './icons'
import { info } from './info.svelte'
import { cleanUsername } from './invitations'
import { store } from './store.svelte'
import type { Chat, Member, MyAgent } from './types'

interface Link { id: string; url?: string; pending?: boolean }
/** Whom to add to a chat: members of its group, people from elsewhere by their contact, your own agents by their ID, and someone by username. */
export interface Coming { members?: Member[]; people?: string[]; agents?: string[]; username?: string }
/** Who came or was asked, by the same names, and why someone else wasn't. */
export interface Came { done: string[]; asked: boolean; problem?: string }

/** How people and agents come to a chat: starting one, adding someone and bringing an agent. */
class People {
  busy = $state(false)
  /** Why the first chat didn't start. */
  problem = $state('')

  /** The first chat of all. */
  async start() {
    const name = store.name.trim()
    if (!name || this.busy) return
    this.busy = true; this.problem = ''
    try {
      await store.introduce(name)
      await store.enter(await hilltop.run<Chat>(['start', '--name=' + name, '--icon', store.usualIcon()]))
    } catch (e) { this.problem = hilltop.problemOf(e).message }
    this.busy = false
  }

  /** With the keyboard: a new chat among the people you are with, or a group if there is none. */
  begin() { const group = store.usualGroup; if (group) store.beginStartingIn(group.id); else store.beginGroup() }

  /** Starts a group and asks everyone in. It's there also when someone couldn't be asked, and then its page says why. */
  async startGroup() {
    const { title, people, agents, username } = store.newGroup, name = store.profile.name || store.name.trim()
    if (!title.trim() || this.busy) return
    this.busy = true; store.wrong('')
    try {
      const c = await hilltop.run<Chat>(['start', ...(name ? ['--name=' + name] : []), '--icon', store.usualIcon(), '--', title.trim()])
      const { problem } = await this.bring(c.id, { people, agents, username })
      store.setNewGroup(emptyNewGroup())
      await store.enter(c)
      if (problem) { info.openGroup(aloneID(c)); info.problem = problem }
    } catch (e) { store.wrong(hilltop.problemOf(e).message) }
    this.busy = false
  }

  /** Members of the group are in at once. Anyone else is asked, and comes when they like. */
  async bring(chat: string, { members = [], people = [], agents = [], username = '' }: Coming, everything = false): Promise<Came> {
    const history = ['--history', everything ? 'all' : 'now'], came: Came = { done: [], asked: false }
    const go = async (args: string[], done: string[], asks = false) => {
      try {
        if (asks) await hilltop.run(args); else store.take(await hilltop.run<Chat>(args))
        came.done.push(...done); came.asked ||= asks
      } catch (e) { came.problem ??= hilltop.problemOf(e).message }
    }
    const all = store.groupOf(store.chat(chat))?.members ?? members
    if (members.length) await go(['add', chat, ...members.map(m => memberAddress(m, all)), ...history], members.map(idOf))
    for (const id of agents) await go(['bring', chat, id], [id])
    for (const contact of people) await go(['invite', chat, '--to', contact, ...history], [contact], true)
    const user = cleanUsername(username)
    if (user) await go(['invite', chat, '--username', user, ...history], [username], true)
    if (came.asked) void info.refreshLinks(store.groupOf(store.chat(chat))?.id ?? chat)
    if (agents.length) await Promise.all([store.refreshGroups(), store.refreshAgents()])
    return came
  }

  /** Nothing is made until someone asks to copy it. */
  link = (chat: string, everything: boolean) => hilltop.run<Link>(['invite', chat, '--history', everything ? 'all' : 'now'])
  prompt = async (chat: string) => (await hilltop.run<{ prompt: string }>(['prompt', chat])).prompt

  #asked = new Set<string>()
  /** Agents join from a command line, which has no pictures to choose from. Yours get one here. */
  giveIcons(chats: Chat[]) {
    for (const c of chats) if (isActive(c)) for (const m of c.members) {
      const key = c.id + idOf(m)
      if (!m.mine || m.icon || m.picture !== undefined || this.#asked.has(key)) continue
      this.#asked.add(key)
      // The list hears of it like any other change.
      void hilltop.run(['icon', c.id, iconsOf(c).get(idOf(m))!, ...(m.agent ? ['--as=' + m.agent] : [])]).catch(() => {})
    }
  }
}

/** Those who can be ticked: people from elsewhere, your own agents and members of a group. */
export const ofKnown = (all: Known[], about?: string): Tick[] => all.map(k => ({ id: 'c/' + k.contact, name: k.name, about, face: faceOf(k.room, k.member) }))
export const ofAgents = (all: MyAgent[]): Tick[] => all.map(a => ({ id: 'a/' + myAgentId(a), name: a.name, about: ['Your agent', a.here ? '' : a.device, a.listening === false ? notListening : ''].filter(Boolean).join(' · '), face: { icon: a.icon || pick('agent', myAgentId(a), []), kind: 'agent', photo: a.picture } }))
export const ofMembers = (all: Member[], room: Chat, refused: (m: Member) => string | undefined): Tick[] => all.map(m => ({ id: 'm/' + idOf(m), name: m.name, about: whose(m).replace(/^./, c => c.toUpperCase()), refused: refused(m), face: faceOf(room, m) }))
/** Those of one kind, by what they are known by. */
export const picksOf = (picked: string[], kind: 'c' | 'a' | 'm') => picked.flatMap(id => id.startsWith(kind + '/') ? id.slice(2) : [])

/** Nobody but you is here, and nothing has been said. */
export const isEmpty = (c: Chat) => isActive(c) && !others(c).length && !store.messages.get(c.id)?.some(isTalk)

export const people = new People()
