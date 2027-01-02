import { tick } from 'svelte'
import { SvelteMap, SvelteSet } from 'svelte/reactivity'
import { canDelete, canEdit, discardEdit, editKey, isActive, isBlankDraft, isGone, isMe, isTalk, isUnread, isUntouchedName, isWhole, joined, lastToSpeak, linkIn, me, names, nextDraft, others, parts, placeOf, renewed, replaceUntouchedName, says, onlyIn, sharePlace, sorted, startEdit, threadOf, withoutWords } from './chats'
import { attachmentOf, sending, summaryOf } from './files'
import { files, newID } from './files.svelte'
import type { Destination } from './found'
import { search } from './found.svelte'
import { aloneID, canWrite, chatsInGroup, chatsOf, directWith, emptyNewChat, emptyNewGroup, everyGroup, isAlone, isGeneral, isNewChatEmpty, isNewChatReady, isNewGroupEmpty, isOpenChat, knownPeople, memberAddress, myAgentsOutside, onlyChat, openChatAsChat, orderedGroups, settleNewChat, sidebarLines } from './groups'
import * as hilltop from './hilltop'
import { invitationLine, invitationTitle, isInvitationGone } from './invitations'
import { applyInvitationGone, hasActiveChat, hasActiveModal, isLookingAtChat, keptFileChats, pruneOpenPlaces, resolveChat, Revision, settleLooking, shouldWithdrawOnDelete, takePendingNotice, type PendingNotice } from './live'
import { markup } from './markup.svelte'
import { android, phone } from './phone'
import { previews } from './previews.svelte'
import { asksAt, noticeOf, seenIn } from './questions'
import { sharing } from './share.svelte'
import { shared } from './shared.svelte'
import { idOf, pick } from './icons'
import { info } from './info.svelte'
import type { AnswerDraft, Appearance, Author, Chat, ChatGroup, Heard, Invitation, Kept, Look, Member, Message, MyAgent, NewChatDraft, NewGroupDraft, OpenChat, PersonalInvitation, Sound } from './types'

const page = 60
const badLink = 'That isn’t a Hilltop link. Copy the whole link and try again.'

export interface Joining { link: string; invitation?: Invitation; icon?: string; busy?: boolean; problem?: string; used?: boolean }
/** `about` says more in a second line, `on` marks what is chosen, `line` sets it apart from the one above, and `items` are a menu of their own. What `alert` marks can't be undone. */
export interface Item { name: string; about?: string; go?: () => void; on?: boolean; key?: string; off?: boolean; line?: boolean; items?: Item[]; alert?: boolean }
export interface Menu { x: number; y: number; items: Item[]; name?: string }
/** A message that has just come, and from where: out of the box of a place, in place of the three dots, or from someone. */
export interface Arrival { id: string; at: number; from: 'someone' | 'dots' | { place: string; x: number; y: number } }
/** What someone was reading, and how far down it was. Nothing at the end of the chat. */
export interface Place { id: string; down: number }
/** The message someone went to, with the words they were looking for. `at` is when it came into view, and `part` is where the words are in a tall one. */
export interface Landing { place: string; id: string; words?: string; /** Only if it can't be seen at the end. */ unseen?: boolean; at?: number; part?: { top: number; height: number } }

/**
 * What is on screen. Every rule about chats is in the command. This asks, listens and remembers, the way ChatStore.swift does.
 */
class Store {
  phase = $state<'loading' | 'ready' | 'failed'>('loading')
  /** How this computer looks, and what you chose in Settings instead. */
  system = $state.raw<Look>({ theme: '', dark: false, round: 1 })
  systemDark = $state(false)
  systemStill = $state(false)
  appearance = $state<Appearance>('auto')
  look = $derived<Look>(this.appearance === 'auto' ? this.system : { theme: '', dark: this.appearance === 'dark', round: this.system.round })
  /** Less motion was asked for. Omarchy says so in the look, and other systems tell the page. */
  still = $derived(this.system.still || this.systemStill)
  dark = $derived(this.look.colors || this.appearance !== 'auto' ? this.look.dark : this.systemDark)
  sound = $state<Sound>('system')
  /** Which one this is. A copy built from source doesn't say. */
  version = ''
  readonly isWindows = navigator.userAgent.includes('Windows')
  update = $state.raw<hilltop.Update>({ state: 'off' })
  groups = $state.raw<ChatGroup[]>([])
  chats = $state.raw<Chat[]>([])
  /** Those, and the chats by themselves that people see as groups. */
  allGroups = $derived(everyGroup(this.groups, this.chats))
  known = $derived(knownPeople(this.groups, this.chats))
  /** A chat of a group you are looking inside without having joined it. */
  looking = $state.raw<Chat>()
  /** The chats anyone in a group can join, as last browsed. */
  openChats = new SvelteMap<string, OpenChat[]>()
  /** Folded groups in the list. */
  folded = new SvelteSet<string>()
  /** Drafts of new chats, by group, and of a new group. */
  newChats = $state<Record<string, NewChatDraft>>({})
  newGroup = $state.raw<NewGroupDraft>(emptyNewGroup())
  lastGroup = $state<string>()
  /** The group New Chat is open for. */
  startingIn = $state<string>()
  /** New Group is open. */
  grouping = $state(false)
  /** The group or chat Add People is open for, or only its agents. */
  adding = $state.raw<{ place: string; agents?: boolean }>()
  /** The group Browse Chats is open for. */
  memberPage = $state<{ room: string; member: string }>()
  statusDrafts = $state<Record<string, string>>({})
  browsingIn = $state<string>()
  /** A group awaiting confirmation before leaving. */
  leavingGroup = $state.raw<ChatGroup>()
  /** Those asking you to join by username, latest first. */
  invitations = $state.raw<PersonalInvitation[]>([])
  /** The invitation you are currently joining, and any error on one. */
  accepting = $state<string>()
  invitationProblem = $state.raw<{ id: string; why: string }>()
  #ignoring = new Set<string>()
  /** Your own agents, wherever they are. */
  agents = $state.raw<MyAgent[]>([])
  /** The message of yours you are asked about before it is deleted. */
  deleting = $state.raw<Message>()
  /** An agent on its way into a chat because you named it after @. */
  #adds: Promise<unknown> = Promise.resolve()
  isStarting = $state(false)
  /** What was said, by place: a chat, or a thread in it. So is everything else about reading and writing. */
  messages = new SvelteMap<string, Message[]>()
  hasEarlier = new SvelteMap<string, boolean>()
  /** Someone is far back here, and what follows isn't loaded up to the newest. What is said meanwhile waits below, unread. */
  hasLater = new SvelteMap<string, boolean>()
  /** The way to a message, until the chat shows it. */
  heading = $state.raw<Landing>()
  /** The message someone has just come to. It can light up for a moment. */
  landed = $state.raw<Landing>()
  /** Below this position things are new, for the line above them. */
  newFrom = new SvelteMap<string, number>()
  offline = new SvelteSet<string>()
  selection = $state<string>()
  joining = $state.raw<Joining>()
  /** Where someone is who has used Hilltop before, on the way in. */
  arriving = $state<'menu' | 'pair' | 'signIn' | 'forgot'>()
  problem = $state('')
  /** The thread it went wrong in, if it did. */
  problemThread = $state<string>()
  /** The thread open in each chat. */
  threads = $state<Record<string, string>>({})
  /** Goes up each time you ask for a thread, or press a notification, so that the message box there takes the keyboard. */
  asked = $state(0)
  /** On a phone the keyboard covers half of what there is to read. So it only comes when you ask to write, which this counts. */
  toWrite = $state(0)
  /** The message whose words are being selected, on a phone. */
  selecting = $state.raw<Message>()
  /** A narrow window shows the thread over its chat, so nobody is reading the chat. */
  covering = $state(false)
  /** Replies that also go to the chat. */
  also = new SvelteSet<string>()
  /** The first messages of threads with something new for you. */
  unreadThreads = new SvelteMap<string, Message[]>()
  /** Where there is room for one of them, the list instead of the chat. */
  listing = $state(false)
  helping = $state(false)
  menu = $state.raw<Menu>()
  drafts = $state<Record<string, string>>({})
  /** One arrival per chat. Clearing its draft doesn't offer it again. */
  greeted = $state<Record<string, string>>({})
  /** The agent's name a thread's box began with. Empty once you've taken it out, and gone once you've sent something. */
  named = $state<Record<string, string>>({})
  /** The message currently open for editing in each place. */
  editing = $state<Record<string, string>>({})
  /** Unsaved words for each message being edited, by chat and message ID. */
  editDrafts = $state<Record<string, string>>({})
  /** What you are answering to questions and haven't sent, by chat and message ID. */
  answers = $state<Record<string, AnswerDraft>>({})
  name = $state('')
  step = $state(0)
  /** Only the icons of the chats, in the list. */
  collapsed = $state(false)
  /** Names given to chats and not saved yet. */
  names = $state<Record<string, string>>({})
  /** A new name of yours that isn't used yet. */
  myName = $state<string>()
  /** The window is in front, so what is on screen is being read. */
  watching = $state(false)
  now = $state(Date.now())
  /** The live message that fades in. */
  arrival = $state.raw<Arrival>()
  sends = $state.raw<{ places: string[] }>({ places: [] })
  /** Long code and messages that were opened, until Hilltop quits. */
  opened = new SvelteSet<string>()
  /** The last emoji chosen from all of them, and the color of skin they come in. */
  emoji = $state.raw<string[]>([])
  tone = $state(0)
  /** As wide as someone made a thread, in the room there was. */
  threadWidth = $state<number>()
  /** The message an emoji is on its way to, until there is news of it. */
  reactingTo?: string
  /** Chats whose messages are ready to be painted. */
  built = $state.raw<string[]>([])
  #visits: string[] = []
  /** Where each chat and thread was left. */
  places = new Map<string, Place>()

  thread = $derived(this.selection ? this.threads[this.selection] : undefined)
  selected = $derived(this.chat(this.selection))
  hasModal = $derived(!!files.movie || hasActiveModal(this))
  unread = $derived(this.chats.filter(isUnread).length)
  /** The group you're in, or were in last. */
  usualGroup = $derived.by(() => {
    for (const id of [this.groupOf(this.selected)?.id, this.lastGroup]) { const g = this.group(id); if (g && isActive(g)) return g }
    return orderedGroups(this.allGroups).find(isActive)
  })
  group(id?: string) { return id ? this.allGroups.find(g => g.id === id) : undefined }
  groupOf(c?: Chat) { return c && this.group(c.group ?? (isAlone(c) ? aloneID(c) : undefined)) }
  /** The name of its group, for where a chat stands away from it. One that is a group by itself has the same name. */
  groupTitle(c?: Chat) { const g = this.groupOf(c); return g?.alone ? undefined : c?.group_title ?? g?.title }
  /** The one chat of a group that has no other. */
  only(g?: ChatGroup) { return g && onlyChat(this.chats, g, this.looking) }
  /** Whether a chat stands for its whole group: General, or the only one. */
  isWhole(c: Chat, g = this.groupOf(c)) { return !!g && (isGeneral(c, g) || this.only(g)?.id === c.id) }
  chat(id?: string) { return resolveChat(this.chats, this.looking, id, this.groups) }

  #icon = ''
  #profile = $state.raw<{ name: string; icon: string; picture?: string }>({ name: '', icon: '' })
  #scrolledUp = new Set<string>()
  /** The notifications currently posted, with the message IDs shown in each. */
  #posted = new Map<string, Set<string>>()
  /** Unjoined open chats with waiting attachments, mapped to their group ID so restarts keep them. */
  #openPlaces: Record<string, string> = {}
  /** Revisions for every list so stale answers never overwrite newer events. */
  #chatsRev = new Revision()
  #groupsRev = new Revision()
  #invitesRev = new Revision()
  #agentsRev = new Revision()
  #openChatsRev = new Revision()
  /** A notification tapped before its chat arrived in this run. */
  #pendingNotice?: PendingNotice
  /** One after another. Otherwise one could still come after it was taken away, or two for one chat. */
  #notices = Promise.resolve()
  /** Why a file couldn't be added to a chat you had left by then. */
  #untold = new Map<string, { why: string; thread?: string }>()
  /** A thread on its way to the screen, and how far the command has said what is new in each. Nothing beyond that counts as read. */
  #entering?: string
  #toldNew = new Map<string, number>()
  #saving = 0
  #hiding = 0
  #lastDelivery = 0
  #hasTried!: () => void
  /** Your chats are here, or it is clear that they can't be read. */
  #tried = new Promise<void>(done => (this.#hasTried = done))

  async begin() {
    let { look, kept, link, front, version, update } = await hilltop.begin()
    this.system = look; this.version = version; this.update = update
    const night = matchMedia('(prefers-color-scheme: dark)')
    const calm = matchMedia('(prefers-reduced-motion: reduce)')
    this.systemStill = calm.matches; calm.addEventListener('change', e => (this.systemStill = e.matches))
    this.systemDark = night.matches; night.addEventListener('change', e => (this.systemDark = e.matches))
    this.appearance = kept?.appearance ?? 'auto'
    this.sound = kept?.sound ?? 'system'
    this.myName = kept?.myName
    this.emoji = kept?.emoji ?? []; this.tone = kept?.tone ?? 0; this.threadWidth = kept?.threadWidth
    this.greeted = kept?.greeted ?? {}
    this.drafts = kept?.drafts ?? {}; this.named = kept?.named ?? {}; this.editing = kept?.editing ?? {}; this.editDrafts = kept?.editDrafts ?? {}; this.answers = kept?.answers ?? {}; markup.lists = kept?.lists ?? {}; previews.off = kept?.noPreview ?? {}
    this.threads = kept?.threads ?? {}
    for (const place of kept?.also ?? []) this.also.add(place)
    this.name = kept?.name ?? ''
    this.step = kept?.step ?? 0
    this.collapsed = kept?.collapsed ?? false
    for (const id of kept?.folded ?? []) this.folded.add(id)
    this.newChats = kept?.newChats ?? {}; this.newGroup = kept?.newGroup ?? emptyNewGroup()
    this.lastGroup = kept?.lastGroup
    this.statusDrafts = kept?.statusDrafts ?? {}
    this.names = kept?.names ?? {}
    this.#openPlaces = { ...(kept?.openPlaces ?? {}) }
    this.#icon = kept?.icon ?? ''
    this.selection = kept?.selection
    if (phone) this.listing = kept?.listing ?? true
    previews.keep = () => this.keep()
    files.keep = () => { this.#noteOpenFiles(); this.keep() }
    files.refused = (place, why) => { if (place === sharePlace) { sharing.back(why); return } const [chat, thread] = parts(place); if (chat === this.selection) this.wrong(why, thread); else this.#untold.set(chat, { why, thread }) }
    hilltop.onLook(l => { this.system = l })
    hilltop.onHeard(e => this.#hear(e))
    hilltop.onPressed(() => void this.#takePressed())
    hilltop.onUpdate(u => (this.update = u))
    hilltop.onLink(l => void this.open(l))
    hilltop.onGiven(() => void sharing.take())
    await files.begin(kept?.files)
    for (const place of Object.keys(files.waiting)) markup.draw(place)
    const watch = () => { const was = this.watching; this.watching = front && document.hasFocus() && !document.hidden; if (this.watching) { this.now = Date.now(); if (!was) this.#missed(); this.#looked() } }
    addEventListener('focus', watch); addEventListener('blur', watch); document.addEventListener('visibilitychange', watch); hilltop.onFront(f => { front = f; watch() }); watch()
    addEventListener('pagehide', () => this.#save())
    setInterval(() => { if (new Date(this.now).getDate() !== new Date().getDate()) this.now = Date.now() }, 30_000)
    if (link) void this.open(link)
    await this.load()
  }

  // MARK: Hearing

  #loading = false
  #reload = false
  #refreshingGroups = false
  #refreshGroupsAgain = false
  #refreshingInvites = false
  #refreshInvitesAgain = false

  async load() {
    if (this.#loading) { this.#reload = true; return }
    this.#loading = true
    try {
      do {
        this.#reload = false
        const cAt = this.#chatsRev.start(), gAt = this.#groupsRev.start()
        const [, chats, groups] = await Promise.all([
          this.#fetchProfile(),
          hilltop.run<Chat[]>(['chats', '--local']),
          hilltop.run<ChatGroup[]>(['groups', '--local']).catch(() => [] as ChatGroup[]),
        ])
        if (!this.#chatsRev.isFresh(cAt) || !this.#groupsRev.isFresh(gAt)) {
          this.#reload = true
          continue
        }
        this.groups = groups
        this.chats = sorted(this.#withGeneralsListed(chats, groups))
        const had = this.selection !== undefined
        if (had && !this.chats.length) sharing.clear()
        await files.only(keptFileChats(this.chats, this.groups, this.looking, this.#openPlaces), had)
        this.#openPlaces = pruneOpenPlaces(this.#openPlaces, this.chats, this.groups, Object.keys(files.waiting))
        // Read on another device while this one wasn't connected.
        for (const id of [...this.#posted.keys()]) if (!id.startsWith('invite/') && !this.chats.some(c => c.id === id && isUnread(c))) this.#withdraw(id)
        if (this.phase === 'loading') for (const c of this.chats) if (!isUnread(c)) void hilltop.withdraw(c.id)
        if (!this.chat(this.selection)) {
          this.selection = chatsOf(sidebarLines(this.groups, this.chats, this.folded, undefined, this.looking))[0]?.id
          this.keep()
        }
        if (this.selection) await this.#read(this.selection)
        this.phase = 'ready'; this.#hasTried()
        void this.refreshAgents()
        void sharing.take()
        void this.#takePressed()
        this.#openPendingNotice()
        this.#enter()
        this.#enterThread()
        // The others are ready before anyone goes to them.
        for (const c of this.chats.slice(0, 40)) if (c.id !== this.selection) await this.#read(c.id)
      } while (this.#reload)
    } catch (e) {
      this.problem = hilltop.problemOf(e).message
      if (this.phase === 'loading') this.phase = 'failed'
      this.#hasTried()
    } finally {
      this.#loading = false
    }
  }
  /** General is open for everyone in its group, even though the command omits `listed` on the first chat. */
  #withGeneralsListed(chats: Chat[], groups = this.groups) {
    const generals = new Set(groups.flatMap(g => g.general ? [g.general] : []))
    return generals.size ? chats.map(c => generals.has(c.id) && !c.listed ? { ...c, listed: true } : c) : chats
  }
  #noteOpenFiles() {
    const look = this.looking
    if (look?.group && Object.keys(files.waiting).some(p => parts(p)[0] === look.id)) this.#openPlaces[look.id] = look.group
  }

  async #fetchProfile() {
    const { name, icon = '', picture } = await hilltop.run<{ name: string; icon?: string; picture?: string }>(['name'])
    // A name being typed to join or start with stays as it is.
    if (name && (!this.name || name !== this.#profile.name && !this.joining)) this.name = name
    this.#profile = { name, icon, picture }
  }
  async refreshProfile() { try { await this.#fetchProfile() } catch { /* It stays as it was. */ } }

  #reading = new Map<string, boolean>()
  /** Fetches the newest page. Overlapping requests for one place become one more afterwards. */
  async #read(place: string) {
    if (this.#reading.has(place)) { this.#reading.set(place, true); return }
    const [id, thread] = parts(place)
    do {
      this.#reading.set(place, false)
      try {
        if (this.hasLater.get(place)) { await this.#readPart(place); continue }
        const fresh = await this.#ask(place, page)
        const { all, more } = joined(place, this.messages.get(place) ?? [], fresh, page)
        this.messages.set(place, all)
        if (more !== undefined) this.hasEarlier.set(place, more)
        if (thread) {
          this.#toldNew.set(place, Math.max(...fresh.map(m => m.pos ?? 0)))
          if (this.#entering === place) this.#setLine(place, fresh[0]?.replies?.unread ? fresh[0].replies.read_to : undefined)
        }
      } catch (e) {
        // It stays as it was, and the next change tries again. A thread that is no longer here closes.
        if (thread && this.threads[id] === thread && hilltop.problemOf(e).code === 'no_message') { delete this.threads[id]; this.keep() }
      }
    } while (this.#reading.get(place))
    this.#reading.delete(place)
    if (this.#entering === place) { this.#entering = undefined; this.#putName(place) }
    if (place === this.selection) this.#markRead()
    else if (place === this.#openPlace()) this.#markThreadRead()
    if (!thread) await this.#readThreads(id)
  }
  #ask(place: string, limit: number, ...where: string[]) {
    const [id, thread] = parts(place), isLook = this.looking?.id === id
    return hilltop.run<Message[]>(['messages', id, ...(thread ? ['--thread', thread] : []), ...(isLook ? [] : ['--local']), '--limit', String(limit), ...where])
  }
  async #readThreads(id: string) {
    const c = this.chats.find(o => o.id === id)
    if (!c || !isActive(c) || !c.unread_threads) { this.unreadThreads.delete(id); return }
    try { this.unreadThreads.set(id, (await hilltop.run<Message[]>(['threads', id, '--local'])).filter(m => m.replies?.unread)) } catch { /* The next change tries again. */ }
  }

  async earlier(place: string) {
    const lead = parts(place)[1] ? 1 : 0, start = () => this.messages.get(place)?.slice(lead).find(m => m.pos !== undefined)?.pos, first = start()
    if (first === undefined) return
    const older = await this.#ask(place, page, '--before', String(first))
    // Someone may have gone to another part of the chat meanwhile.
    if (start() !== first) return
    const now = this.messages.get(place)!, have = new Set(now.map(m => m.id))
    this.messages.set(place, [...now.slice(0, lead), ...older.filter(m => !have.has(m.id)), ...now.slice(lead)])
    this.hasEarlier.set(place, older.length >= page)
  }

  // MARK: Far back

  /** On from the last message that is loaded. The last page meets the newest message, and then the chat is as it always is. */
  async later(place: string) {
    const end = () => this.messages.get(place)?.findLast(m => m.pos !== undefined)?.pos, last = end()
    if (!this.hasLater.get(place) || last === undefined) return
    const next = await this.#ask(place, page, '--after', String(last))
    if (!this.hasLater.get(place) || end() !== last) return
    const now = this.messages.get(place)!, have = new Set(now.map(m => m.id))
    this.messages.set(place, [...now, ...next.filter(m => !have.has(m.id))])
    if (next.length < page) await this.#meet(place)
  }
  /** Straight to the newest, from however far. */
  async toNewest(place: string) { if (this.hasLater.get(place)) { this.places.delete(place); await this.#meet(place) } }
  /** Nothing is missing any more. What was said meanwhile starts below a line. */
  async #meet(place: string, line = true) {
    this.hasLater.delete(place)
    if (line && place === this.#openPlace()) this.#entering = place
    await this.#read(place)
    const c = this.selected, mine = c && me(c)
    if (line && place === c?.id && mine && c.unread) this.#setLine(place, mine.read_to)
  }
  /** The same messages as they are now. */
  async #readPart(place: string) {
    const list = this.messages.get(place)!, lead = parts(place)[1] ? 1 : 0, first = list.slice(lead).find(m => m.pos !== undefined)?.pos
    if (first === undefined) return
    const fresh = await this.#ask(place, Math.min(list.length - lead, 1000), '--after', String(first - 1))
    if (this.messages.get(place) === list) this.messages.set(place, renewed(place, list, fresh))
    else if (this.#reading.has(place)) this.#reading.set(place, true)
  }
  /** So that a chat or thread opens at its newest message. */
  #forgetPart(place: string) { this.places.delete(place); if (this.hasLater.delete(place)) this.messages.delete(place) }

  #going = 0
  /**
   * Opens the chat at a message, or the thread it is in, however far back that is. One that isn't loaded comes with what was said around it, and only then does the chat open.
   * A tall message shows the part with these words, which may also be the name of a file.
   */
  async go(m: Destination, words?: string, unseen?: boolean) {
    const run = ++this.#going, thread = onlyIn(m), place = placeOf(m.chat, thread)
    if (!this.chat(m.chat)) return
    const has = (list?: Message[]) => list?.some(o => o.id === m.id)
    let around: { messages: Message[]; earlier: boolean; later: boolean } | undefined
    if (!has(this.messages.get(place))) {
      try { around = await this.#around(place, m.pos) } catch { /* The chat opens where it was. */ }
      if (run !== this.#going) return
    }
    const there = has(around?.messages ?? this.messages.get(place)), at = there ? { id: m.id, down: 120 } : undefined
    if (around && there) {
      this.messages.set(place, around.messages); this.hasEarlier.set(place, around.earlier)
      if (around.later) this.hasLater.set(place, true); else this.hasLater.delete(place)
    }
    // Said before it opens, or it would count as read to the end.
    if (at) { this.places.set(place, at); this.#scrolledUp.add(place) }
    this.show(m.chat)
    if (thread) this.openThread(thread, at); else { if (!unseen || this.covering) this.closeThread(); this.asked++ }
    if (!at) return
    this.heading = { place, id: m.id, words, unseen }
    if (around && !around.later) void this.#read(place)
  }
  async #around(place: string, pos?: number) {
    const half = page / 2, thread = parts(place)[1]
    // Still waiting to go, so it is at the end.
    if (pos === undefined) { const all = await this.#ask(place, page); return { messages: all, earlier: all.length >= page, later: false } }
    const [lead, up, down] = await Promise.all([thread ? this.#ask(place, 1) : [], this.#ask(place, half, '--before', String(pos + 1)), this.#ask(place, half, '--after', String(pos))])
    return { messages: [...lead, ...[...up, ...down].filter(m => m.id !== lead[0]?.id)], earlier: up.length >= half, later: down.length >= half }
  }

  #hear(e: Heard) {
    switch (e.type) {
      case 'ready': case 'vault_changed': void this.load(); break
      case 'message': if (e.message) { this.#insert(e.message); this.#answeredInThread(e.message) } break
      case 'reacted': if (e.message) { if (e.message.id === this.reactingTo) this.reactingTo = undefined; this.replace(e.message) } break
      case 'group':
        if (e.group) {
          this.#updateGroup(e.group)
          if (e.group.state !== 'gone' && e.group.chats?.some(id => !this.chats.some(c => c.id === id))) void this.refreshGroups()
        }
        break
      case 'invitation':
        if (e.invitation) this.arrivedInvitation(e.invitation)
        break
      case 'changed':
        if (!e.view) break
        this.#update(e.view)
        if (this.messages.has(e.view.id)) void this.#read(e.view.id)
        if (this.threads[e.view.id]) void this.#read(placeOf(e.view.id, this.threads[e.view.id]))
        break
      case 'progress': if (e.progress) files.progress(e.progress); break
      case 'connection': if (e.online) { this.offline.delete(e.server ?? ''); files.tryAgain() } else this.offline.add(e.server ?? ''); break
      case 'wake': {
        const w = e.wake, id = e.chat
        const said = w?.messages ?? []
        if (!w || !id || !said.length) break
        const { title, text } = noticeOf(w)
        this.#notice(async () => {
          if (!this.#shouldNotify(id)) return
          // The desktop sounds once until you look. Android alerts for each message.
          const sound = (!android && this.#posted.has(id)) || this.sound === 'none' ? '' : this.sound
          const ids = this.#posted.get(id) ?? new Set<string>()
          for (const m of said) ids.add(m.id)
          this.#posted.set(id, ids)
          await hilltop.notify(id, w.thread ?? '', title, text, sound, seenIn(w), { ...w, group: this.chat(id)?.group, unread: this.chat(id)?.unread })
        })
        break
      }
    }
  }

  #isOlder(c: Chat) { const shown = this.chats.find(o => o.id === c.id)?.changed; return shown !== undefined && c.changed !== undefined && c.changed < shown }
  #update(c: Chat) {
    if (this.#isOlder(c)) return
    this.#chatsRev.touch()
    if (!isUnread(c)) this.#withdraw(c.id)
    // Your own name or icon changed, perhaps from a command line.
    const mine = me(c), was = this.chats.find(o => o.id === c.id)
    if (mine && was && (mine.name !== me(was)?.name || mine.icon !== me(was)?.icon || mine.picture !== me(was)?.picture)) void this.refreshProfile()
    if (!c.listed && this.groups.some(g => g.general === c.id)) c = { ...c, listed: true }
    this.chats = sorted([...this.chats.filter(o => o.id !== c.id), c])
    this.selection ??= c.id
    this.#hideReplyingOnTime()
    this.#openPendingNotice()
    if (c.id === this.selection) { this.#markRead(); this.#markThreadRead() }
  }

  #updateGroup(g: ChatGroup) {
    this.#groupsRev.touch()
    if (g.state === 'gone') {
      this.#openChatsRev.touch()
      this.groups = this.groups.filter(o => o.id !== g.id)
      this.folded.delete(g.id)
      this.openChats.delete(g.id)
      if (this.startingIn === g.id) this.startingIn = undefined
      if (this.browsingIn === g.id) this.browsingIn = undefined
      if (this.adding?.place === g.id) this.adding = undefined
      if (this.leavingGroup?.id === g.id) this.leavingGroup = undefined
      return
    }
    const i = this.groups.findIndex(o => o.id === g.id)
    if (i < 0) {
      this.groups = [...this.groups, g]
      if (g.general) this.chats = this.#withGeneralsListed(this.chats, this.groups)
      return
    }
    const was = this.groups[i]!.changed
    if (was !== undefined && g.changed !== undefined && g.changed < was) return
    this.groups = this.groups.with(i, g)
    if (g.general) this.chats = this.#withGeneralsListed(this.chats, this.groups)
  }

  /** Where it is said, of the places that are here. */
  #placesOf(m: Message) { return [...(onlyIn(m) ? [] : [m.chat]), ...(isTalk(m) ? [placeOf(m.chat, threadOf(m))] : [])].filter(place => this.messages.has(place)) }
  #insert(m: Message) {
    files.arrived(m)
    const said = this.#answered(m)
    for (const place of this.#placesOf(m)) {
      const now = this.messages.get(place)!, at = now.findIndex(o => o.id === m.id)
      // It comes with the rest, once you get there.
      if (at < 0 && this.hasLater.get(place)) continue
      this.messages.set(place, order(at >= 0 ? now.with(at, m) : [...now, m]))
      if (at < 0) this.#arrive(m, place, said)
    }
  }

  /** The same message, with something about it changed. A deleted one leaves unless it has replies. */
  replace(m: Message) {
    for (const place of this.#placesOf(m)) {
      const now = this.messages.get(place)!
      this.messages.set(place, isGone(m)
        ? now.filter(o => o.id !== m.id || o.local)
        : now.map(o => o.id === m.id && !o.local ? m : o))
    }
    this.#tidyAfter(m)
  }
  #quote(m: Message) {
    const excerpt = m.deleted ? 'Message deleted' : says(m)
    for (const [place, list] of this.messages) {
      if (parts(place)[0] !== m.chat || !list.some(o => o.reply_to?.id === m.id)) continue
      this.messages.set(place, list.map(o => o.reply_to?.id === m.id ? { ...o, reply_to: { ...o.reply_to, excerpt } } : o))
    }
  }
  /** A message that has gone takes along what was only for it. */
  #tidyAfter(m: Message) {
    if (!m.deleted) return
    this.#quote(m)
    shared.forget(m.chat)
    if (info.showing && this.selection === m.chat) { const c = this.chat(m.chat); if (c) void shared.refresh(c) }
    search.forget(m.chat, m.id)
    const c = this.chats.find(o => o.id === m.chat)
    if (android) void hilltop.withdraw(m.chat, m.id)
    if (shouldWithdrawOnDelete(this.#posted, m.chat, m.id, !!c && isUnread(c))) this.#withdraw(m.chat, !this.#posted.has(m.chat))
    let dirty = false
    for (const [place, id] of Object.entries(this.editing)) {
      if (id === m.id && parts(place)[0] === m.chat) { discardEdit(this.editing, this.editDrafts, place); dirty = true }
    }
    if (this.answers[editKey(m.chat, m.id)]) { delete this.answers[editKey(m.chat, m.id)]; dirty = true }
    if (dirty) this.keep()
    const open = this.#openPlace()
    if (this.selection === m.chat && open && (m.id !== this.thread || isGone(m))) {
      const left = this.messages.get(open)
      if (left && !left.some(o => !o.deleted) && this.isBlank(open)) this.closeThread()
    }
  }
  /** Deletes a message of yours for everyone. You were asked already. */
  async deleteMessage(m: Message) {
    const c = this.chats.find(o => o.id === m.chat)
    if (!c || !canDelete(c, m)) return
    const thread = this.thread
    this.wrong('')
    const was = [...this.messages.entries()]
      .filter(([place, list]) => parts(place)[0] === m.chat && list.some(o => o.id === m.id))
      .map(([place, list]) => [place, list.find(o => o.id === m.id)!] as const)
    const current = this.messages.get(m.chat)?.find(o => o.id === m.id) ?? m
    this.replace(withoutWords(current))
    try {
      this.replace(await hilltop.run<Message>(['delete', m.chat, m.id]))
    } catch (e) {
      for (const [place, old] of was) {
        const list = this.messages.get(place)
        if (!list) continue
        this.messages.set(place, order([...list.filter(o => o.id !== old.id), old]))
        this.#quote(old)
      }
      if (this.selection === m.chat) this.wrong(hilltop.problemOf(e).message, thread === this.thread ? thread : undefined)
    }
  }

  /** A message takes the place of the sign that it was coming, in one step. The command says the same a moment later. */
  #answered(m: Message) {
    const c = this.chats.find(c => c.id === m.chat), who = c?.members.find(o => m.from && idOf(o) === idOf(m.from)), left = who?.replying?.filter(r => r.thread ? r.thread !== threadOf(m) : onlyIn(m))
    if (!c || !who?.replying || left!.length === who.replying.length) return false
    this.chats = this.chats.map(o => o === c ? { ...c, members: c.members.map(o => o === who ? { ...who, replying: left } : o) } : o)
    // While someone else is still replying, the dots stay theirs.
    return !this.replying(this.chats.find(o => o.id === c.id), onlyIn(m)).length
  }
  #arrive(m: Message, place: string, said: boolean) {
    if (place !== this.selection && place !== this.#openPlace() || this.#scrolledUp.has(place) || this.joining) return
    const at = performance.now(), last = this.#lastDelivery
    this.#lastDelivery = at
    // A burst of messages while catching up isn't played one by one.
    if (this.arrival?.id !== m.id && m.from && !isMe(m.from) && at - last < 200) return
    this.arrival = { id: m.id, at, from: said ? 'dots' : 'someone' }
  }

  /** Who has a reply on its way to the chat, or to a thread in it. */
  replying(c: Chat | undefined, thread?: string): Member[] {
    if (!c || !isActive(c)) return []
    return others(c).filter(m => m.replying?.some(r => (r.thread || undefined) === thread && !r.pending && r.until > Date.now()))
  }
  #hideReplyingOnTime() {
    clearTimeout(this.#hiding)
    const next = Math.min(...this.chats.flatMap(c => c.members.flatMap(m => (m.replying ?? []).map(r => r.until))).filter(t => t > Date.now()))
    if (next < Infinity) this.#hiding = window.setTimeout(() => { this.chats = [...this.chats]; this.#hideReplyingOnTime() }, next - Date.now() + 50)
  }

  // MARK: Going somewhere

  #dismissModals() {
    this.startingIn = undefined; this.grouping = false; this.adding = undefined; this.browsingIn = undefined; this.memberPage = undefined; this.leavingGroup = undefined; this.deleting = undefined
    this.helping = false; this.menu = undefined; this.selecting = undefined
  }
  draftChat(id: string) {
    const chat = this.chat(id)
    if (chat) return chat
    for (const group of this.groups.filter(isActive)) {
      const open = this.openChats.get(group.id)?.find(o => o.id === id)
      if (open) return openChatAsChat(open, group)
    }
  }

  // A reply can be waiting in an open chat you haven't joined. Only consult the local directory.
  async findDraftChats(missing: Set<string>, signal: AbortSignal) {
    for (const group of this.groups.filter(isActive)) {
      if (!missing.size || signal.aborted) break
      const prior = this.openChats.get(group.id)
      const list = await hilltop.run<OpenChat[]>(['browse', group.id, '--local']).catch(() => undefined)
      if (list && !signal.aborted && this.openChats.get(group.id) === prior) {
        this.openChats.set(group.id, list)
        for (const chat of list) missing.delete(chat.id)
      }
    }
  }

  /** Skip the usual jump to an unanswered question or a different thread. Keep any edit for later. */
  resumeDraft(place: string) {
    const [id, thread] = parts(place)
    const chat = this.draftChat(id)
    if (!chat || !canWrite(chat) || this.isBlank(place)) return
    this.#going++
    delete this.editing[place]
    if (this.selection !== id) {
      if (thread) this.threads[id] = thread
      else delete this.threads[id]
    }
    const group = this.groupOf(chat)
    if (isOpenChat(chat) && group && this.looking?.id !== id) this.visitOpen(chat, group)
    else this.show(id)
    if (thread) this.openThread(thread)
    else { this.closeThread(); this.asked++ }
    this.keep()
  }
  /** Opens a chat from the list. If it asks you something and nothing else in it is new, that is where it opens. */
  openFromList(id: string) {
    const c = this.chats.find(c => c.id === id), to = c && (id !== this.selection || this.listing) && asksAt(c)
    if (to) void this.go(to, undefined, true); else { this.show(id); this.asked++ }
  }
  show(id: string) {
    this.#pendingNotice = undefined
    this.joining = undefined; this.listing = false; this.wrong('')
    if (this.looking && this.looking.id !== id) {
      shared.forget(this.looking.id)
      this.looking = undefined
    }
    if (id !== this.selection) this.#go(id)
    // Clear modal dialogs only after selection moved, so the chat behind them is never marked read.
    this.#dismissModals()
    const c = this.selected
    const g = this.groupOf(c)
    if (g) { this.lastGroup = g.id; this.keep() }
    if (c?.marked_unread) void this.#change(['read', id])
    this.#looked()
  }
  #go(id: string) {
    this.#going++
    if (this.selection) this.newFrom.delete(this.selection)
    this.selection = id
    this.#visits = [id, ...this.#visits.filter(o => o !== id)]
    this.#build(id)
    if (this.places.has(id)) this.#scrolledUp.add(id); else this.#scrolledUp.delete(id)
    if (!this.messages.has(id)) void this.#read(id)
    this.#enter()
    this.#enterThread()
    this.keep()
    const late = this.#untold.get(id)
    if (late) { this.#untold.delete(id); this.wrong(late.why, late.thread) }
  }
  /** The line above what is new, from how far this chat was read before now. */
  #enter() {
    const c = this.selected, mine = c && me(c)
    if (c && mine && isActive(c) && c.unread > 0) this.#setLine(c.id, mine.read_to)
    this.#markRead()
  }
  /** You're back. What was said in the open chat and thread in the meantime starts below a line. Call it before that counts as read. */
  #missed() {
    const c = this.selected, mine = c && me(c), place = this.#openPlace()
    if (!c || !mine || !isActive(c) || this.phase !== 'ready') return
    if (c.unread > 0) this.#setLine(c.id, mine.read_to)
    const replies = place ? this.messages.get(place)?.[0]?.replies : undefined
    if (place && replies?.unread) this.#setLine(place, replies.read_to)
  }
  /** What is unread in a chat may all be in its threads. Then the chat has no line. */
  #setLine(place: string, from?: number) {
    if (this.hasLater.get(place)) return
    if (from !== undefined && this.messages.get(place)?.some(m => (m.pos ?? 0) > from && isTalk(m) && !(m.from && isMe(m.from)))) this.newFrom.set(place, from)
    else this.newFrom.delete(place)
  }
  wrong(problem: string, thread?: string) { this.problem = problem; this.problemThread = problem ? thread : undefined }
  /** What went wrong, for one message box. The chat's own says it when the thread it happened in is closed. */
  problemIn(thread?: string) { return this.problemThread === thread || !thread && this.problemThread !== this.thread ? this.problem : '' }

  #openPlace() { return this.selection && this.thread ? placeOf(this.selection, this.thread) : undefined }
  /** Opens a thread beside its chat, with its message box ready. It starts at the newest reply. */
  openThread(thread: string, at?: Place, answering?: Author) {
    const id = this.selection
    if (!id) return
    this.asked++; this.wrong('')
    if (this.threads[id] === thread) {
      const place = placeOf(id, thread)
      this.#forgetName(place); this.#putName(place, answering)
      return
    }
    if (at) this.places.set(placeOf(id, thread), at); else this.#forgetPart(placeOf(id, thread))
    this.threads[id] = thread
    this.#enterThread(answering)
    this.keep()
  }
  /** Opens a message's thread, or starts one, ready to answer it. */
  replyTo(m: Message) {
    // With replies under it, you go on from the last of them.
    this.openThread(threadOf(m), undefined, m.from?.agent && !m.replies ? m.from : undefined)
    this.toWrite++
  }
  /** The next thread with something new, in this chat and then in the others. */
  async openNewReplies() {
    const start = this.selection
    const here = (this.unreadThreads.get(start ?? '') ?? []).find(m => threadOf(m) !== this.thread)
    if (here) { this.joining = undefined; this.listing = false; this.openThread(threadOf(here)); return }
    for (const c of this.chats) {
      if (c.id === start || !isActive(c) || !c.unread_threads) continue
      const next = await hilltop.run<Message[]>(['threads', c.id, '--local']).then(all => all.find(m => m.replies?.unread), () => undefined)
      if (this.selection !== start) return
      if (next) { this.show(c.id); this.openThread(threadOf(next)); return }
    }
  }
  closeThread() {
    const id = this.selection
    if (!id || !this.threads[id]) return
    this.newFrom.delete(placeOf(id, this.threads[id]))
    delete this.threads[id]
    this.keep()
    // What was said in the chat while the thread covered it is new now.
    if (this.covering) { this.covering = false; this.#enter() }
  }
  #enterThread(answering?: Author) {
    const id = this.selection, place = this.#openPlace()
    if (!id || !place) return
    if (this.places.has(place)) this.#scrolledUp.add(place); else this.#scrolledUp.delete(place)
    this.newFrom.delete(place)
    this.#entering = place
    // The message you point at is there at once.
    const first = this.messages.get(id)?.find(m => m.id === this.thread)
    if (first && !this.messages.has(place)) this.messages.set(place, [first])
    this.#forgetName(place); this.#putName(place, answering)
    void this.#read(place)
  }
  /** From a notification, to the chat or the thread it was about, ready for an answer. */
  /** What else to put away when a notification leads to a chat. */
  notified = () => {}
  async #takePressed() {
    if (this.phase !== 'ready') return
    for (const p of await hilltop.pressed().catch(() => null) ?? []) if (p.text) void this.#answer(p.chat, p.thread || undefined, p.text, p.seen); else this.#openNotified(p.chat, p.thread)
  }
  /** Sends what was written in a notification. If that can't be done, the words wait in the message box they were meant for. */
  async #answer(chat: string, thread: string | undefined, text: string, seen?: string) {
    try {
      this.#insert(await hilltop.run<Message>(['send', chat, '-', '--id', newID(), ...(thread ? ['--reply', thread] : []), ...(seen ? ['--seen', seen] : [])], text))
    } catch (e) {
      const { code, message } = hilltop.problemOf(e), where = code === 'no_message' ? undefined : thread, place = placeOf(chat, where)
      this.write(place, [this.drafts[place] ?? '', text].filter(Boolean).join('\n'))
      files.refused(place, message)
      const title = this.chats.find(c => c.id === chat)?.title ?? 'Hilltop'
      void hilltop.notify(chat, where ?? '', title, `Not sent: “${text.length > 120 ? text.slice(0, 120) + '…' : text}”\n${message}`, this.sound === 'none' ? '' : this.sound)
    }
  }
  #openPendingNotice() {
    const p = takePendingNotice(this.#pendingNotice, this.chats)
    if (!p) return
    this.#pendingNotice = undefined
    this.#openNotified(p.chat, p.thread)
  }
  #openNotified(id: string, thread?: string) {
    files.movie = undefined
    if (id.startsWith('invite/')) { this.notified(); this.listing = true; void this.refreshInvitations(); return }
    if (!this.chats.some(c => c.id === id)) {
      this.#pendingNotice = { chat: id, thread }
      void this.load()
      return
    }
    this.#pendingNotice = undefined
    this.notified()
    // You asked for what was just said, and not for where you were.
    if (id !== this.selection) this.#forgetPart(id)
    const c = this.chats.find(c => c.id === id), to = !thread && c && asksAt(c)
    if (to) { void this.go(to, undefined, true).then(() => { if (this.selection === id) this.closeThread() }); return }
    this.show(id)
    if (thread) this.openThread(thread); else { this.closeThread(); this.asked++ }
  }

  #near() { const i = this.chats.findIndex(c => c.id === this.selection); return [1, -1, 2, -2].flatMap(by => this.chats[i + by]?.id ?? []) }
  /** Eight at most. The one nobody was in for longest goes, never one next to this. */
  #build(id: string) {
    if (this.built.includes(id)) return
    const near = this.#near(), last = (o: string) => { const i = this.#visits.indexOf(o); return i < 0 ? 999 : i }
    const gone = this.built.length < 8 ? undefined : this.built.filter(o => o !== this.selection && !near.includes(o)).sort((a, b) => last(b) - last(a))[0]
    this.built = [...this.built.filter(o => o !== gone), id]
  }
  /** Gets one more neighbor ready. */
  buildNext() {
    if (this.selection) this.#build(this.selection)
    const next = this.#near().find(id => !this.built.includes(id) && this.messages.has(id))
    if (next) this.#build(next)
  }

  /** The chat above or below in the list. */
  move(by: number, all = this.chats) {
    const i = all.findIndex(c => c.id === this.selection), to = all[Math.min(Math.max(i + by, 0), all.length - 1)]
    if (to) this.openFromList(to.id)
  }

  // MARK: Reading

  scrolled(place: string, atEnd: boolean) {
    if (!atEnd) { this.#scrolledUp.add(place); return }
    this.#scrolledUp.delete(place)
    if (place === this.selection) this.#markRead(); else if (place === this.#openPlace()) this.#markThreadRead()
  }
  /** A thread or Chat Info came to lie over the chat, or to lie beside it again. What was said meanwhile is new now. */
  cover(covering: boolean) { if (covering !== this.covering) { this.covering = covering; if (!covering) this.#enter() } }
  #isLooking(id: string) {
    return isLookingAtChat({
      watching: this.watching, selection: this.selection, id,
      joining: !!this.joining, listing: this.listing,
      hasModal: this.hasModal, helping: this.helping,
    })
  }
  #shouldNotify(id: string) { return !this.#isLooking(id) && this.chats.some(c => c.id === id && isUnread(c)) }
  looked() { this.#looked() }
  closeModal() {
    if (files.movie) files.movie = undefined
    else if (this.memberPage) this.memberPage = undefined
    else if (this.deleting) this.deleting = undefined
    else if (this.leavingGroup) this.leavingGroup = undefined
    else if (this.browsingIn) { this.browsingIn = undefined; this.wrong('') }
    else if (this.startingIn || this.grouping || this.adding) { this.startingIn = undefined; this.grouping = false; this.adding = undefined; this.wrong('') }
    this.#looked()
  }
  #looked() { if (this.selection && this.#isLooking(this.selection)) { this.#withdraw(this.selection); this.#markRead(); this.#markThreadRead() } }
  #withdraw(id: string, force = false) { this.#notice(async () => { if (this.#posted.delete(id) || force || android && id.startsWith('invite/')) await hilltop.withdraw(id) }) }
  #notice(what: () => Promise<void>) { this.#notices = this.#notices.then(what).catch(() => {}) }
  #told = new Map<string, number>()
  /** The latest reading on its way. A mark made now waits for it, or it would be taken away again. */
  #reads?: Promise<void>
  #markRead() {
    const c = this.selected, mine = c && me(c)
    if (!c || !mine || this.covering || this.hasLater.get(c.id) || this.#scrolledUp.has(c.id) || !this.#isLooking(c.id) || !isActive(c) || !this.messages.has(c.id) || c.head <= mine.read_to || this.#told.get(c.id) === c.head) return
    this.#told.set(c.id, c.head)
    this.#reads = this.#change(['read', c.id, '--to', String(c.head)])
  }
  /** Reading the chat says nothing about its threads, so the open one has a mark of its own. */
  #markThreadRead() {
    const c = this.selected, place = this.#openPlace(), thread = this.thread
    if (!c || !place || !thread || this.hasLater.get(place) || this.#scrolledUp.has(place) || !this.#isLooking(c.id) || !isActive(c) || this.#entering === place) return
    const until = this.#toldNew.get(place) ?? 0, last = this.messages.get(place)?.slice(1).findLast(m => (m.pos ?? Infinity) <= until && !(m.from && isMe(m.from)))?.pos
    if (!last || last <= (this.#told.get(place) ?? 0)) return
    this.#told.set(place, last)
    void this.#change(['read', c.id, '--thread', thread, '--to', String(last)], place).then(() => this.#readThreads(c.id))
  }
  async #change(args: string[], place = args[1]!) {
    try {
      const c = await hilltop.run<Chat>(args), shown = this.chats.find(o => o.id === c.id)
      if (!this.#isOlder(c) && !(shown && shown.head > c.head)) this.chats = sorted([...this.chats.filter(o => o.id !== c.id), c])
    } catch { this.#told.delete(place) }
  }

  // MARK: The chats themselves

  /** Does something to a chat and shows how it is afterwards. */
  async act(args: string[]): Promise<boolean> {
    this.wrong('')
    try {
      await this.#reads
      const c = await hilltop.run<Chat>(args)
      this.take(c)
      return true
    } catch (e) { this.wrong(hilltop.problemOf(e).message); return false }
  }
  /** A chat as the command gave it after a change. */
  take(c: Chat) { this.#update(c); if (this.messages.has(c.id)) void this.#read(c.id) }
  /** Has agents wait for their name, for everyone in the chat, or lets them answer without it. */
  pause(id: string, on: boolean) { return this.act([on ? 'pause' : 'resume', id, '--local']) }
  toggle(c: Chat) { void this.act([isUnread(c) ? 'read' : 'unread', c.id]) }
  wearIcon(id: string, icon: string) { this.#icon = icon; this.keep(); return this.act(['icon', id, icon]) }
  wearPicture(id: string, path: string) { return this.act(['icon', id, '--picture=' + path]) }
  /** The groups and chats as they are now, in one step, so a chat never shows without its heading. */
  async refreshGroups() {
    if (this.#refreshingGroups) { this.#refreshGroupsAgain = true; return }
    this.#refreshingGroups = true
    try {
      do {
        this.#refreshGroupsAgain = false
        const cAt = this.#chatsRev.start(), gAt = this.#groupsRev.start()
        const [groups, chats] = await Promise.all([
          hilltop.run<ChatGroup[]>(['groups', '--local']).catch(() => this.groups),
          hilltop.run<Chat[]>(['chats', '--local']),
        ])
        if (!this.#chatsRev.isFresh(cAt) || !this.#groupsRev.isFresh(gAt)) {
          this.#refreshGroupsAgain = true
          continue
        }
        this.groups = groups
        this.chats = sorted(this.#withGeneralsListed(chats, groups))
      } while (this.#refreshGroupsAgain)
    } catch { /* Stays as it was. */ } finally {
      this.#refreshingGroups = false
    }
  }
  toggleGroup(g: ChatGroup) { if (this.folded.has(g.id)) this.folded.delete(g.id); else this.folded.add(g.id); this.keep() }
  /** One sheet at a time. This one takes the place of any other. */
  #sheet() { this.joining = undefined; this.startingIn = undefined; this.grouping = false; this.adding = undefined; this.browsingIn = undefined; this.wrong('') }
  beginStartingIn(group: string) { this.#sheet(); this.startingIn = group }
  beginGroup() { this.#sheet(); this.grouping = true; void this.refreshAgents() }
  /** Adding people to a group, or to one of its chats. */
  add(place: string, agents = false) { this.#sheet(); this.adding = { place, agents }; void this.refreshAgents() }
  addTo(c: Chat, agents = false) { const g = this.groupOf(c); this.add(g && this.isWhole(c, g) ? g.id : c.id, agents) }
  needsGroupName(group: string): boolean { return this.group(group)?.automatic_title === true }
  newChat(group: string): NewChatDraft { return this.newChats[group] ?? emptyNewChat() }
  setNewChat(group: string, next: NewChatDraft) {
    const settled = settleNewChat(next, this.group(group)?.members ?? [])
    if (isNewChatEmpty(settled)) delete this.newChats[group]; else this.newChats[group] = settled
    this.keep()
  }
  setNewGroup(next: NewGroupDraft) { this.newGroup = next; this.keep() }
  async startChatIn(group: string) {
    const draft = this.newChat(group), all = this.group(group)?.members
    if (!all || !isNewChatReady(draft, this.needsGroupName(group)) || this.isStarting) return
    this.isStarting = true; this.wrong('')
    try {
      const name = draft.group.trim(), people = draft.picks ? all.filter(m => draft.people.includes(idOf(m))) : []
      const c = await hilltop.run<Chat>([
        'start', '--in', group,
        ...(name ? ['--group-title=' + name] : []),
        ...(draft.picks ? ['--unlisted'] : []),
        ...people.flatMap(m => ['--with', memberAddress(m, all)]),
        '--', draft.title.trim(),
      ])
      delete this.newChats[group]
      await this.refreshGroups()
      await this.enter(c)
    } catch (e) { this.wrong(hilltop.problemOf(e).message) }
    this.isStarting = false
  }
  /** The chat between you and someone in a group. It starts with the first press. */
  async writeTo(m: Member, group: ChatGroup) {
    const there = m.contact && directWith(this.chats, m.contact)
    if (there) { this.openFromList(there.id); return }
    this.wrong('')
    try {
      const c = await hilltop.run<Chat>(['start', '--in', group.id, '--with', m.seat])
      await this.refreshGroups()
      await this.enter(c)
    } catch (e) { this.wrong(hilltop.problemOf(e).message) }
  }
  async refreshAgents() {
    const at = this.#agentsRev.start()
    try {
      const next = await hilltop.run<MyAgent[]>(['agents'])
      if (this.#agentsRev.isFresh(at)) this.agents = next
    } catch { /* Older command without Phase 3 agents. */ }
  }
  // MARK: Invitations by username

  async refreshInvitations() {
    if (this.#refreshingInvites) { this.#refreshInvitesAgain = true; return }
    this.#refreshingInvites = true
    try {
      do {
        this.#refreshInvitesAgain = false
        const at = this.#invitesRev.start()
        const now = await hilltop.run<PersonalInvitation[]>(['invitations'])
        if (!this.#invitesRev.isFresh(at)) {
          this.#refreshInvitesAgain = true
          continue
        }
        for (const old of this.invitations) if (!now.some(o => o.id === old.id)) this.#withdraw('invite/' + old.id)
        this.invitations = now.filter(i => !this.#ignoring.has(i.id))
      } while (this.#refreshInvitesAgain)
    } catch { /* Older command without Phase 4 invitations. */ } finally {
      this.#refreshingInvites = false
    }
  }
  forgetInvitations() {
    this.#invitesRev.touch()
    for (const old of this.invitations) this.#withdraw('invite/' + old.id)
    this.invitations = []; this.invitationProblem = undefined
  }
  arrivedInvitation(inv: PersonalInvitation) {
    if (isInvitationGone(inv)) {
      const next = applyInvitationGone(this.invitations, this.invitationProblem, inv)
      if (next.dropped) this.#dropInvitation(inv.id)
      return
    }
    this.#invitesRev.touch()
    if (this.invitations.some(o => o.id === inv.id) || this.#ignoring.has(inv.id)) return
    this.invitations = [inv, ...this.invitations]
    if (!this.watching || this.joining) {
      const key = 'invite/' + inv.id
      this.#notice(async () => {
        const sound = this.#posted.has(key) || this.sound === 'none' ? '' : this.sound
        this.#posted.set(key, new Set())
        await hilltop.notify(key, '', invitationTitle(inv), invitationLine(inv), sound)
      })
    }
  }
  #dropInvitation(id: string) {
    this.#invitesRev.touch()
    this.invitations = this.invitations.filter(o => o.id !== id)
    this.#withdraw('invite/' + id)
    if (this.invitationProblem?.id === id) this.invitationProblem = undefined
  }
  async acceptInvitation(id: string, fallbackName?: string) {
    if (this.accepting) return
    this.accepting = id; this.invitationProblem = undefined
    try {
      const name = this.#profile.name || fallbackName || ''
      const args = ['accept', id, ...(name ? ['--name', name] : []), '--icon', this.usualIcon()]
      const chat = await hilltop.run<Chat>(args)
      await this.refreshGroups()
      this.#dropInvitation(id)
      await this.enter(chat)
    } catch (e) {
      this.invitationProblem = { id, why: hilltop.problemOf(e).message }
    } finally {
      this.accepting = undefined
    }
  }
  async ignoreInvitation(id: string) {
    const place = this.invitations.findIndex(o => o.id === id)
    const was = place >= 0 ? this.invitations[place] : undefined
    this.#ignoring.add(id); this.#dropInvitation(id)
    try {
      await hilltop.run(['ignore', id])
    } catch (e) {
      if (hilltop.problemOf(e).code === 'no_invitation') return
      this.#ignoring.delete(id)
      this.#invitesRev.touch()
      if (was && !this.invitations.some(o => o.id === was.id)) {
        const next = [...this.invitations]; next.splice(Math.min(place, next.length), 0, was); this.invitations = next
      }
      this.invitationProblem = { id, why: hilltop.problemOf(e).message }
    }
  }
  agentsOutside(c: Chat): MyAgent[] { return myAgentsOutside(this.agents, c) }
  /** Puts an agent you named after @ into the chat. What you send waits for it, so it is there to be woken. */
  addNamed(m: Member, thread?: string) {
    const id = this.selection
    if (!id) return
    const before = this.#adds
    this.#adds = (async () => {
      await before
      if (!await this.addFromGroup(id, [m], false) && this.selection === id) this.problemThread = thread
    })()
  }
  /** Those of its group who aren't in this chat yet. */
  missingFrom(c: Chat): Member[] {
    const g = this.groupOf(c)
    if (!g) return []
    const have = new Set(c.members.map(idOf))
    return [...g.members.filter(m => !isMe(m) && m.kind === 'person'), ...g.members.filter(m => !isMe(m) && m.kind === 'agent')].filter(m => !have.has(idOf(m)))
  }
  async addFromGroup(chatId: string, people: Member[], everything: boolean): Promise<boolean> {
    const c = this.chat(chatId)
    if (!c || !isActive(c) || !people.length) return false
    if (this.selection === chatId) this.wrong('')
    const all = this.groupOf(c)?.members ?? c.members
    try {
      const now = await hilltop.run<Chat>(['add', chatId, ...people.map(m => memberAddress(m, all)), '--history', everything ? 'all' : 'now'])
      this.take(now)
      return true
    } catch (e) { if (this.selection === chatId) this.wrong(hilltop.problemOf(e).message); return false }
  }
  browse(groupId: string) {
    this.#sheet(); this.browsingIn = groupId
    void this.refreshOpenChats(groupId)
  }
  async refreshOpenChats(groupId: string) {
    this.#openChatsRev.touch()
    const at = this.#openChatsRev.start()
    try {
      const found = await hilltop.run<OpenChat[]>(['browse', groupId])
      if (!this.#openChatsRev.isFresh(at)) return
      this.openChats.set(groupId, found ?? [])
      if (this.browsingIn === groupId) this.wrong('')
    } catch (e) { if (this.#openChatsRev.isFresh(at) && this.browsingIn === groupId) this.wrong(hilltop.problemOf(e).message) }
  }
  visitOpen(open: OpenChat, group: ChatGroup) {
    if (hasActiveChat(this.chats, open.id)) { this.show(open.id); return }
    // Previews have no change counter. Start each visit with fresh lists and threads.
    shared.forget(open.id)
    for (const place of this.messages.keys()) if (parts(place)[0] === open.id) {
      this.#forgetPart(place)
      this.messages.delete(place)
    }
    const c = openChatAsChat(open, group)
    this.looking = c
    this.show(c.id)
    void this.#read(c.id)
  }
  visitOpened(opened: { chat: string; title: string }, fromChatId: string) {
    if (hasActiveChat(this.chats, opened.chat)) { this.show(opened.chat); return }
    const g = this.groupOf(this.chat(fromChatId))
    if (!g) return
    this.visitOpen({ id: opened.chat, title: opened.title }, g)
    void this.refreshOpenChats(g.id).then(() => {
      const now = this.openChats.get(g.id)?.find(o => o.id === opened.chat)
      if (now && this.looking?.id === opened.chat) this.looking = openChatAsChat(now, g)
    })
  }
  /** Joins a chat from the list of those in its group, and opens it. */
  async joinFrom(open: OpenChat, group: ChatGroup) {
    const mine = await this.joinOpen(openChatAsChat(open, group), why => this.wrong(why))
    if (mine) { await this.refreshGroups(); this.show(mine.id) }
  }
  async joinOpen(chat = this.looking, refused = (why: string) => files.refused(chat!.id, why)): Promise<Chat | undefined> {
    const c = chat
    if (!c) return undefined
    if (this.selection === c.id) this.wrong('')
    try {
      const mine = await hilltop.run<Chat>(['enter', c.id])
      this.looking = settleLooking(this.looking, c.id)
      delete this.#openPlaces[c.id]
      this.#update(mine)
      await this.#read(mine.id)
      return mine
    } catch (e) {
      refused(hilltop.problemOf(e).message)
      return undefined
    }
  }
  /** Does something to a group and shows how it is afterwards. One that is a single chat changes with that. */
  async #changeGroup(id: string, what: string, ...more: string[]): Promise<boolean> {
    const g = this.group(id)
    if (g?.alone) return this.act([what, g.general!, ...more])
    this.wrong('')
    try {
      this.#updateGroup(await hilltop.run<ChatGroup>([what, id, ...more]))
      await this.refreshGroups()
      return true
    } catch (e) { this.wrong(hilltop.problemOf(e).message); return false }
  }
  async setStatus(first: string, text: string) {
    this.take(await hilltop.run<Chat>(['status', first, '-', '--local'], text.trim()))
    await this.refreshGroups()
    if (this.statusDrafts[first] === text) { delete this.statusDrafts[first]; this.keep() }
  }
  async renameGroup(id: string, title: string) {
    const g = this.group(id)
    if (!g || !title.trim() || title === g.title) { delete this.names[id]; this.keep(); return }
    if (await this.#changeGroup(id, 'rename', '--', title) && this.names[id] === title) { delete this.names[id]; this.keep() }
  }
  pinGroup(id: string, on: boolean) { return this.#changeGroup(id, on ? 'pin' : 'unpin') }
  wearGroupIcon(id: string, icon: string) { this.#icon = icon; this.keep(); return this.#changeGroup(id, 'icon', icon) }
  wearGroupPicture(id: string, path: string) { return this.#changeGroup(id, 'icon', '--picture=' + path) }
  /** The group's own icon, for everyone in it: a color for its letters, or a picture. */
  setGroupColor(id: string, color: string) { return this.#changeGroup(id, 'icon', '--group', '--color=' + color) }
  setGroupPicture(id: string, path: string) { return this.#changeGroup(id, 'icon', '--group', '--picture=' + path) }
  async removeFromGroup(id: string, m: Member): Promise<boolean> {
    if (m.mine && m.agent) {
      if (!await this.act(['dismiss', this.group(id)?.general ?? id, '--agent=' + m.agent])) return false
      await Promise.all([this.refreshGroups(), this.refreshAgents()])
      return true
    }
    return this.#changeGroup(id, 'remove', m.seat)
  }
  async leaveGroup(id: string) {
    this.leavingGroup = undefined
    info.close()
    await this.#changeGroup(id, 'leave')
  }
  #purgeChat(id: string) {
    shared.forget(id)
    files.forgetChat(id); this.#untold.delete(id); this.#withdraw(id); delete this.#openPlaces[id]
    const from = (place: string) => parts(place)[0] === id
    for (const kept of [this.messages, this.hasEarlier, this.hasLater, this.newFrom, this.also, this.unreadThreads, this.places, this.#scrolledUp, this.#toldNew, this.#told]) for (const place of [...kept.keys()]) if (from(place)) kept.delete(place)
    for (const kept of [this.drafts, this.greeted, this.named, this.editing, this.editDrafts, this.answers, this.threads, this.names, this.statusDrafts]) for (const place of Object.keys(kept)) if (from(place)) delete kept[place]
    this.built = this.built.filter(o => o !== id); this.#visits = this.#visits.filter(o => o !== id)
  }
  async forgetGroup(id: string) {
    const g = this.group(id)
    if (!g || isActive(g)) return
    if (g.alone) { await this.forget(g.general!); return }
    this.wrong('')
    try { await hilltop.run(['forget', id]) } catch (e) { this.wrong(hilltop.problemOf(e).message); return }
    this.#groupsRev.touch(); this.#chatsRev.touch(); this.#openChatsRev.touch()
    const gone = chatsInGroup(this.chats, g).map(c => c.id)
    this.groups = this.groups.filter(o => o.id !== id)
    delete this.newChats[id]; delete this.names[id]; this.folded.delete(id); this.openChats.delete(id)
    if (this.looking?.group === id) this.looking = undefined
    for (const cid of gone) this.#purgeChat(cid)
    this.chats = this.chats.filter(c => c.group !== id)
    if (!this.chat(this.selection)) {
      this.selection = undefined; if (phone) this.listing = true
      const next = chatsOf(sidebarLines(this.groups, this.chats, this.folded))[0]
      if (next) this.#go(next.id)
    }
    this.keep()
  }

  /** Deletes a chat you're no longer in. Nothing from it stays here, and nothing that was typed. */
  async forget(id: string) {
    this.wrong('')
    try { await hilltop.run(['forget', id]) } catch (e) { this.wrong(hilltop.problemOf(e).message); return }
    this.#chatsRev.touch()
    this.#purgeChat(id)
    for (const kept of [this.newChats, this.names]) delete kept['g' + id]
    this.chats = this.chats.filter(c => c.id !== id)
    // You may have gone to another chat meanwhile.
    if (this.selection === id) { this.selection = undefined; if (phone) this.listing = true; if (this.chats[0]) this.#go(this.chats[0].id) }
    this.keep()
  }

  // MARK: Writing

  /** Nothing is there to send. The name alone isn't, as long as it is the one that was put there. */
  isBlank(place: string) { return isBlankDraft(this.drafts[place], this.named[place]) && !files.has(place) && !files.adding.get(place) }
  /** Once a file is attached the name addresses that reply, even without more words. */
  #forgetName(place: string) { if (isUntouchedName(this.drafts[place], this.named[place]) && this.isBlank(place)) { delete this.drafts[place]; delete this.named[place] } }
  /** Only in an empty box, and only once for each answer. */
  #putName(place: string, answering?: Author) {
    const chat = this.selected
    if (place !== this.#openPlace() || !chat || !isActive(chat) || chat.agents_paused !== true || !this.isBlank(place)) return
    const who = answering ?? lastToSpeak(this.messages.get(place))
    const agent = who?.agent ? chat.members.find(m => idOf(m) === idOf(who)) : undefined
    if (replaceUntouchedName(this.drafts, this.named, place, agent?.name)) this.keep()
  }
  /** An agent you had named has answered in the open thread, so what you say next is probably for it too. */
  #answeredInThread(m: Message) {
    const place = placeOf(m.chat, threadOf(m))
    if (!isTalk(m) || !m.from?.agent) return
    const lastMine = this.messages.get(place)?.findLast(o => isTalk(o) && o.from && isMe(o.from))
    if (lastMine && names(lastMine, idOf(m.from))) this.#putName(place, m.from)
  }

  /** What someone types. The name goes whole when they begin to delete it. */
  write(place: string, text: string) {
    const { draft, named } = nextDraft(this.drafts[place], this.named[place], text)
    markup.wrote(place, this.drafts[place], draft)
    if (draft) this.drafts[place] = draft; else delete this.drafts[place]
    if (named !== undefined) this.named[place] = named
    this.keep()
  }
  sendAlso(place: string, on: boolean) { if (on) this.also.add(place); else this.also.delete(place); this.keep() }

  // MARK: Editing

  edit(m: Message, thread?: string) {
    const c = this.chats.find(o => o.id === m.chat)
    if (!c || !canEdit(c, m)) return
    this.wrong('')
    startEdit(this.editing, this.editDrafts, placeOf(m.chat, thread), m)
    this.keep()
    this.asked++; this.toWrite++
  }
  /** The last thing you said in the chat or the thread. False if there is nothing to edit. */
  editLast(thread?: string): boolean {
    const c = this.selected
    if (!c) return false
    const last = this.messages.get(placeOf(c.id, thread))?.findLast(m => canEdit(c, m))
    if (!last) return false
    this.edit(last, thread)
    return true
  }
  editText(m: Message) { return this.editDrafts[editKey(m.chat, m.id)] ?? m.text }
  writeEdit(m: Message, text: string) {
    const key = editKey(m.chat, m.id)
    if (this.editDrafts[key] === text) return
    this.editDrafts[key] = text
    this.keep()
  }
  cancelEdit(place: string) {
    if (!discardEdit(this.editing, this.editDrafts, place)) return
    this.asked++
    this.keep()
  }
  async saveEdit(place: string) {
    const id = this.editing[place]
    if (!id) return
    const [chat, thread] = parts(place), key = editKey(chat, id)
    const was = this.messages.get(place)?.find(m => m.id === id)
    const text = this.editDrafts[key] ?? was?.text ?? ''
    if (!text.trim()) return
    this.wrong(''); delete this.editing[place]; delete this.editDrafts[key]; this.asked++; this.keep()
    if (was && text === was.text) return
    // On screen at once, and as it was if the command doesn't take it.
    if (was) this.replace({ ...was, text, edited: true })
    try {
      this.replace(await hilltop.run<Message>(['edit', chat, id, '-', '--local'], text))
    } catch (e) {
      if (was) this.replace(was)
      if (!this.editing[place]) this.editing[place] = id
      this.editDrafts[key] = text; this.keep()
      if (this.selection === chat) this.wrong(hilltop.problemOf(e).message, thread)
    }
  }

  /**
   * Sends what is written in the chat, or in one of its threads. `from` is where the last line of it ends in the window.
   * Or what came from another program, to the chat you `picked` for it.
   */
  async send(thread?: string, { chat, from, picked }: { chat?: string; from?: { x: number; y: number }; picked?: string } = {}) {
    // Capture target, place and draft before the first wait so switching chats can never send another chat's draft.
    const targetId = picked ?? chat ?? this.selection
    if (!targetId) return
    const to = placeOf(targetId, thread), place = picked ? sharePlace : to
    const wasLooking = !picked && this.looking?.id === targetId ? this.looking : undefined
    if (this.isBlank(place)) return
    const draft = this.drafts[place] ?? '', list = markup.lists[place], also = !!thread && this.also.has(place), preview = previews.at(place, draft), without = previews.isOff(place, draft) ? previews.off[place] : undefined
    // A picture pasted a moment ago goes with the words.
    if (files.adding.get(place) && !await files.settled(place)) return
    if (files.has(place) && !await markup.finish(place)) return
    const text = markup.says(place, draft), carried = files.in(place)
    if (!text.trim() && !carried.length) return
    const restore = () => {
      files.set(place, [...carried, ...files.in(place)])
      if (also) this.also.add(place)
      this.write(place, [draft, this.drafts[place] ?? ''].filter(Boolean).join('\n'))
      if (list !== undefined) markup.lists[place] = list
      previews.restore(place, preview, without)
    }
    this.also.delete(place)
    delete this.named[place]; this.write(place, ''); files.set(place, []); previews.forget(place)
    let c: Chat | undefined
    if (wasLooking) {
      c = await this.joinOpen(wasLooking)
      if (!c) { restore(); return }
    } else {
      c = this.chats.find(o => o.id === targetId)
    }
    const mine = c && me(c)
    if (!c || !isActive(c)) { restore(); return }
    if (!mine) { restore(); files.refused(place, 'Your name isn’t set in this chat yet.'); return }
    if (this.selection === c.id) this.wrong('')
    // You see it arrive, unless you are in the middle of joining another.
    if (picked) { sharing.close(); if (!this.joining) { this.show(c.id); void tick().then(() => { if (this.covering) { info.close(); this.closeThread() } }) } }
    const places = [to, ...(also ? [c.id] : [])], id = newID()
    // On screen at once. The command may be waiting on a slow connection.
    const m: Message = { id, chat: c.id, at: Date.now(), kind: 'message', text, in_chat: !thread || also, pending: true, local: true, from: { seat: mine.seat, name: mine.name, label: mine.label, icon: mine.icon, mine: true } }
    const first = thread ? this.messages.get(to)?.[0] : undefined
    if (carried.length) { m.files = carried.map(attachmentOf); m.summary = summaryOf(m.files) }
    if (preview) m.preview = preview
    if (thread) { m.thread = thread; if (first) m.reply_to = { id: first.id, from: first.from?.label, seat: first.from?.seat, agent: first.from?.agent, excerpt: says(first) } }
    for (const p of places) { this.newFrom.delete(p); this.#scrolledUp.delete(p); this.messages.set(p, [...(this.messages.get(p) ?? []), m]); if (this.hasLater.get(p)) void this.#meet(p, false) }
    this.sends = { places }
    this.arrival = { id, at: performance.now(), from: from && !carried.length ? { place, ...from } : 'someone' }
    await this.#adds
    try {
      const where = [...(thread ? ['--reply', thread] : []), ...(also ? ['--also-to-chat'] : []), ...(without ? ['--no-preview'] : [])]
      // With files the answer comes as soon as the command has copies of its own. The running listener does the sending.
      this.#insert(await (carried.length ? hilltop.run<Message>(['send', c.id, '--from-json', '--local', ...where], JSON.stringify({ id, text, ...sending(carried) }))
        : hilltop.run<Message>(['send', c.id, '-', '--id', id, ...where], text)))
      files.sent(carried)
    } catch (e) {
      // The words come back only if the command never accepted them.
      const waiting = places.filter(p => this.messages.get(p)?.some(o => o.id === id && o.local))
      for (const p of waiting) this.messages.set(p, this.messages.get(p)!.filter(o => o.id !== id))
      if (waiting.length < places.length) { files.sent(carried); return }
      restore()
      files.refused(place, hilltop.problemOf(e).message)
    }
  }
  /** Says something in a thread from elsewhere than its message box. An agent that waits for its name hears of it only with that. */
  async say(c: Chat, thread: string, words: string, to?: Author) {
    const agent = c.agents_paused && to?.agent ? c.members.find(m => idOf(m) === idOf(to)) : undefined
    const text = agent && !words.includes('@' + agent.name) ? '@' + agent.name + (words.includes('\n') ? '\n' : ' ') + words : words
    this.#insert(await hilltop.run<Message>(['send', c.id, '-', '--id', newID(), '--reply', thread], text))
  }
  async again(m: Message) {
    try { this.#insert(await hilltop.run<Message>(['retry', m.chat, m.id, '--local'])) } catch (e) { this.wrong(hilltop.problemOf(e).message, onlyIn(m)) }
  }
  async takeBack(m: Message) {
    try {
      await hilltop.run(['take-back', m.chat, m.id, '--local'])
      for (const place of this.#placesOf(m)) this.messages.set(place, this.messages.get(place)!.filter(o => o.id !== m.id))
    } catch (e) { this.wrong(hilltop.problemOf(e).message, onlyIn(m)) }
  }

  // MARK: Starting and joining

  startJoining() { this.#sheet(); this.joining = { link: '' } }
  /** The first name you give is yours everywhere. After that, another one is only for the chat you give it to. */
  async introduce(name: string) {
    if (this.#profile.name && this.chats.some(isActive)) return
    await hilltop.run(['name', '--local', '--', name])
    this.#profile.name = name
  }
  /** Goes into a chat you have just started or joined. */
  async enter(c: Chat) {
    this.#update(c)
    await this.#read(c.id)
    if (this.#profile.name) this.name = this.#profile.name
    this.arriving = undefined
    if (info.showsGroup) info.close()
    this.show(c.id)
    this.keep()
  }

  async open(typed: string) {
    this.#pendingNotice = undefined
    sharing.stepAside()
    this.notified()
    this.#dismissModals()
    const link = linkIn(typed)
    if (!link) { this.joining = { link: '', problem: badLink }; return }
    this.joining = { link, busy: true }
    try {
      const invitation = await hilltop.run<Invitation>(['look', '-'], link)
      // A link can be what starts Hilltop. Whether you are in that chat is only known once your chats are here.
      await this.#tried
      if (this.joining?.link !== link) return
      if (this.chats.some(c => c.id === invitation.chat && isActive(c))) { this.joining = undefined; this.show(invitation.chat); return }
      const taken = [...(invitation.icons_taken ?? []), this.inviterIcon(invitation)]
      this.joining = { link, invitation, icon: pick('person', link, taken, this.usualIcon()) }
    } catch (e) {
      if (this.joining?.link !== link) return
      const p = hilltop.problemOf(e)
      this.joining = { link, problem: p.code === 'bad_link' ? badLink : p.message, used: p.code === 'link_used' }
    }
  }
  inviterIcon(i: Invitation) { return i.inviter_icon || pick('person', (i.inviter_seat ?? i.chat) + '/', i.icons_taken ?? []) }
  get profile() { return this.#profile }
  /** Your name in every chat, and in any you start or join later. */
  async setName(name: string) {
    await hilltop.run(['name', '--local', '--', name])
    this.#profile = { ...this.#profile, name }; this.name = name
    await this.load()
  }
  async setIcon(icon: string) {
    await hilltop.run(['icon', '--local', '--', icon])
    this.#profile = { ...this.#profile, icon, picture: undefined }
    await this.load()
  }
  async setPicture(path: string) {
    await hilltop.run(['icon', '--local', '--picture=' + path])
    await this.refreshProfile()
    await this.load()
  }
  get myPicture() { return this.#profile.picture }
  /** The one you usually have, if it's known. */
  get myIcon() { return [this.#profile.icon, this.#icon, ...this.chats.filter(isActive).map(c => me(c)?.icon)].find(i => i) ?? '' }
  /** The one you chose for every chat, or the last you chose for any. Otherwise one that is chosen here, once. */
  usualIcon() {
    return this.myIcon || (this.#icon = pick('person', crypto.randomUUID(), []))
  }

  async join() {
    const j = this.joining, name = this.name.trim(), own = j?.invitation?.own_device
    if (!j?.invitation || j.busy || (!name && !own)) return
    this.joining = { ...j, busy: true, problem: undefined }
    try {
      if (!own) await this.introduce(name)
      if (own) await this.#come(await hilltop.run<Chat>(['join', '-'], j.link)); else await this.#joinAs(j.link, name, j.icon!)
    } catch (e) {
      if (this.joining?.link !== j.link) return
      const p = hilltop.problemOf(e)
      this.joining = p.code === 'link_used' ? { link: j.link, problem: p.message, used: true } : { ...j, busy: false, problem: p.message }
    }
  }
  async #joinAs(link: string, name: string, icon: string) {
    const c = await hilltop.run<Chat>(['join', '-', '--name=' + name, '--icon', icon], link)
    // The invitation may be days old. Go by who is here now.
    const taken = others(c).flatMap(m => m.icon ?? []), mine = me(c)
    await this.#come(mine?.picture === undefined && taken.includes(icon) ? await hilltop.run<Chat>(['icon', c.id, pick('person', mine ? idOf(mine) : name, taken)]).catch(() => c) : c)
  }
  async #come(c: Chat) { if (c.group) await this.refreshGroups(); await this.enter(c) }
  /** Joins the group that a message asks you into, with your usual name and icon. Gives back what went wrong. */
  async joinAsked(m: Message): Promise<string | undefined> {
    try {
      await this.#joinAs(m.invitation!.url, this.#profile.name || this.name, this.usualIcon())
      void this.#read(m.chat)
    } catch (e) { return hilltop.problemOf(e).message }
  }
  pasted(text: string) { if (isWhole(text)) void this.open(text) }

  // MARK: Remembering

  /** This computer was signed out, and the command has deleted the chats. Nothing from them stays, and nothing that was typed. */
  async clear() {
    this.#chatsRev.touch(); this.#groupsRev.touch(); this.#agentsRev.touch(); this.#openChatsRev.touch()
    for (const id of [...this.#posted.keys()]) this.#withdraw(id)
    this.groups = []; this.chats = []; this.agents = []; this.looking = undefined; this.selection = undefined; this.threads = {}; this.drafts = {}; this.greeted = {}; this.named = {}; this.editing = {}; this.editDrafts = {}; this.answers = {}; this.newChats = {}; this.newGroup = emptyNewGroup(); this.lastGroup = undefined; this.names = {}; this.statusDrafts = {}; this.memberPage = undefined; this.#openPlaces = {}; this.name = ''; this.#profile = { name: '', icon: '' }
    for (const kept of [this.messages, this.hasEarlier, this.hasLater, this.newFrom, this.offline, this.also, this.unreadThreads, this.opened, this.places, this.folded, this.openChats, this.#scrolledUp, this.#toldNew, this.#told]) kept.clear()
    this.joining = undefined; this.arriving = undefined; this.#dismissModals(); this.#pendingNotice = undefined; this.myName = undefined; this.#icon = ''; this.listing = false; this.covering = false
    this.forgetInvitations(); this.#ignoring.clear(); this.accepting = undefined
    this.heading = undefined; this.landed = undefined; search.clear()
    this.built = []; this.#visits = []; this.#entering = undefined; this.wrong('')
    this.phase = 'ready'
    shared.clear(); previews.clear(); markup.clear(); sharing.clear()
    await Promise.all([files.clear(), this.#save()])
  }

  resize(by: -1 | 0 | 1) { this.step = by ? Math.min(Math.max(this.step + by, -3), 8) : 0; this.keep() }
  keep() { clearTimeout(this.#saving); this.#saving = window.setTimeout(() => this.#save(), 300) }
  /** Quits once what was typed is safe. */
  async quit() { await markup.leave(); await this.#save(); await hilltop.quit() }
  async restartToUpdate() { await markup.leave(); await this.#save(); await hilltop.restartToUpdate() }
  async updateInTray(since: number, idle: () => boolean) {
    if (idle() && await this.#save() && idle()) await hilltop.updateInTray(since)
  }
  #save() {
    clearTimeout(this.#saving)
    this.#noteOpenFiles()
    this.#openPlaces = pruneOpenPlaces(this.#openPlaces, this.chats, this.groups, Object.keys(files.waiting))
    const answers = $state.snapshot(this.answers), named = $state.snapshot(this.named), editing = $state.snapshot(this.editing), editDrafts = $state.snapshot(this.editDrafts), newChats = $state.snapshot(this.newChats), folded = [...this.folded]
    const kept: Kept = { selection: this.selection, drafts: $state.snapshot(this.drafts), named: Object.keys(named).length ? named : undefined, editing: Object.keys(editing).length ? editing : undefined, editDrafts: Object.keys(editDrafts).length ? editDrafts : undefined, answers: Object.keys(answers).length ? answers : undefined, files: files.waiting, lists: markup.lists, threads: $state.snapshot(this.threads), also: [...this.also], noPreview: Object.keys(previews.off).length ? $state.snapshot(previews.off) : undefined, name: this.name, icon: this.#icon || undefined, step: this.step, appearance: this.appearance, sound: this.sound, myName: this.myName, collapsed: this.collapsed || undefined, folded: folded.length ? folded : undefined, newChats: Object.keys(newChats).length ? newChats : undefined, newGroup: isNewGroupEmpty(this.newGroup) ? undefined : this.newGroup, lastGroup: this.lastGroup, names: $state.snapshot(this.names), statusDrafts: $state.snapshot(this.statusDrafts), openPlaces: Object.keys(this.#openPlaces).length ? this.#openPlaces : undefined, emoji: this.emoji.length ? this.emoji : undefined, tone: this.tone || undefined, threadWidth: this.threadWidth, listing: phone ? this.listing : undefined }
    if (Object.keys(this.greeted).length) kept.greeted = $state.snapshot(this.greeted)
    return hilltop.keep(kept).then(() => true, () => false)
  }
}

/** In the chat's order, then what is still waiting to go. */
const order = (list: Message[]) => list.sort((a, b) => (a.pos ?? Infinity) === (b.pos ?? Infinity) ? a.at - b.at : (a.pos ?? Infinity) - (b.pos ?? Infinity))

export const store = new Store()

