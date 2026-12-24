import { SvelteMap, SvelteSet } from 'svelte/reactivity'
import { isActive, isMe, isTalk, isUnread, isWhole, linkIn, me, others, says, showsInChat, sorted } from './chats'
import * as hilltop from './hilltop'
import { idOf, pick } from './icons'
import type { Chat, Heard, Invitation, Kept, Look, Member, Message } from './types'

const page = 60
const badLink = 'That isn’t a Hilltop link. Copy the whole link and try again.'

export interface Joining { link: string; invitation?: Invitation; icon?: string; busy?: boolean; problem?: string; used?: boolean }
export interface Menu { x: number; y: number; items: { name: string; go: () => void }[] }
/** What someone was reading, and how far down it was. Nothing at the end of the chat. */
export interface Place { id: string; down: number }

/**
 * What is on screen. Every rule about chats is in the command. This asks, listens and remembers, the way ChatStore.swift does.
 */
class Store {
  phase = $state<'loading' | 'ready' | 'failed'>('loading')
  look = $state.raw<Look>({ theme: '', dark: false, round: 1 })
  chats = $state.raw<Chat[]>([])
  messages = new SvelteMap<string, Message[]>()
  hasEarlier = new SvelteMap<string, boolean>()
  /** Below this position things are new, for the line above them. */
  newFrom = new SvelteMap<string, number>()
  offline = new SvelteSet<string>()
  selection = $state<string>()
  joining = $state.raw<Joining>()
  problem = $state('')
  /** In a narrow tile, the list instead of the chat. */
  listing = $state(false)
  jumping = $state(false)
  helping = $state(false)
  menu = $state.raw<Menu>()
  drafts = $state<Record<string, string>>({})
  name = $state('')
  step = $state(0)
  /** The window is in front, so what is on screen is being read. */
  watching = $state(false)
  now = $state(Date.now())
  /** The live message that fades in. */
  arrival = $state.raw<{ id: string; at: number }>()
  sends = $state(0)
  /** Long code and messages that were opened, until Hilltop quits. */
  opened = new SvelteSet<string>()
  /** Chats whose messages are ready to be painted. */
  built = $state.raw<string[]>([])
  #visits: string[] = []
  /** Where each chat was left. */
  places = new Map<string, Place>()

  selected = $derived(this.chats.find(c => c.id === this.selection))
  unread = $derived(this.chats.filter(isUnread).length)

  #icon = ''
  #profile = { name: '', icon: '' }
  #atEnd = true
  #posted = new Set<string>()
  #saving = 0
  #hiding = 0
  #lastDelivery = 0

  async begin() {
    let { look, kept, link, front } = await hilltop.begin()
    this.look = look
    this.drafts = kept?.drafts ?? {}
    this.name = kept?.name ?? ''
    this.step = kept?.step ?? 0
    this.#icon = kept?.icon ?? ''
    this.selection = kept?.selection
    hilltop.onLook(l => { this.look = l })
    hilltop.onHeard(e => this.#hear(e))
    hilltop.onOpen(id => { if (this.chats.some(c => c.id === id)) this.show(id) })
    hilltop.onLink(l => void this.open(l))
    const watch = () => { this.watching = front && document.hasFocus() && !document.hidden; if (this.watching) { this.now = Date.now(); this.#looked() } }
    addEventListener('focus', watch); addEventListener('blur', watch); document.addEventListener('visibilitychange', watch); hilltop.onFront(f => { front = f; watch() }); watch()
    addEventListener('pagehide', () => this.#save())
    setInterval(() => { if (new Date(this.now).getDate() !== new Date().getDate()) this.now = Date.now() }, 30_000)
    if (link) void this.open(link)
    await this.load()
  }

  // MARK: Hearing

  async load() {
    try {
      const [profile, chats] = await Promise.all([hilltop.run<{ name: string; icon?: string }>(['name']), hilltop.run<Chat[]>(['chats', '--local'])])
      this.#profile = { name: profile.name, icon: profile.icon ?? '' }
      if (profile.name && !this.name) this.name = profile.name
      this.chats = sorted(chats)
      if (!chats.some(c => c.id === this.selection)) this.selection = this.chats[0]?.id
      if (this.selection) await this.#read(this.selection)
      this.phase = 'ready'
      this.#enter()
      // The others are ready before anyone goes to them.
      for (const c of this.chats.slice(0, 40)) if (c.id !== this.selection) await this.#read(c.id)
    } catch (e) {
      this.problem = hilltop.problemOf(e).message
      if (this.phase === 'loading') this.phase = 'failed'
    }
  }

  #reading = new Map<string, boolean>()
  /** Fetches the newest page. Overlapping requests for one chat become one more afterwards. */
  async #read(id: string) {
    if (this.#reading.has(id)) { this.#reading.set(id, true); return }
    do {
      this.#reading.set(id, false)
      try {
        const fresh = await hilltop.run<Message[]>(['messages', id, '--local', '--limit', String(page)])
        const now = this.messages.get(id) ?? [], first = Math.min(...fresh.map(m => m.pos ?? Infinity)), have = new Set(fresh.map(m => m.id))
        // Earlier pages stay, as long as they still meet the newest one.
        const earlier = fresh.length >= page && now.some(m => (m.pos ?? -1) >= first) ? now.filter(m => (m.pos ?? Infinity) < first) : []
        this.messages.set(id, [...earlier, ...fresh, ...now.filter(m => m.local && !have.has(m.id))])
        if (!earlier.length) this.hasEarlier.set(id, fresh.length >= page)
      } catch { /* It stays as it was, and the next change tries again. */ }
    } while (this.#reading.get(id))
    this.#reading.delete(id)
    if (id === this.selection) this.#markRead()
  }

  async earlier(id: string) {
    const first = this.messages.get(id)?.find(m => m.pos !== undefined)?.pos
    if (first === undefined) return
    const older = await hilltop.run<Message[]>(['messages', id, '--local', '--limit', String(page), '--before', String(first)])
    const now = this.messages.get(id) ?? [], have = new Set(now.map(m => m.id))
    this.messages.set(id, [...older.filter(m => !have.has(m.id)), ...now])
    this.hasEarlier.set(id, older.length === page)
  }

  #hear(e: Heard) {
    switch (e.type) {
      case 'ready': case 'vault_changed': case 'device_removed': void this.load(); break
      case 'message': if (e.message) this.#insert(e.message); break
      case 'reacted': {
        const m = e.message, now = m && this.messages.get(m.chat)
        if (m && now) this.messages.set(m.chat, now.map(o => o.id === m.id && !o.local ? m : o))
        break
      }
      case 'changed':
        if (!e.view) break
        this.#update(e.view)
        if (this.messages.has(e.view.id)) void this.#read(e.view.id)
        break
      case 'connection': if (e.online) this.offline.delete(e.server ?? ''); else this.offline.add(e.server ?? ''); break
      case 'wake': {
        const w = e.wake, id = e.chat
        // A reply that shows only in a thread can't be opened here yet, so it doesn't call anyone to it.
        const said = w?.messages.filter(showsInChat) ?? []
        if (!w || !id || !said.length || !this.#shouldNotify(id)) break
        const last = said.slice(-3).map(m => m.from ? `${m.from.name}: ${says(m)}` : says(m))
        this.#posted.add(id)
        void hilltop.notify(id, w.title, [...(said.length > 3 ? [`${said.length - 3} earlier`] : []), ...last].join('\n'))
        break
      }
    }
  }

  #isOlder(c: Chat) { const shown = this.chats.find(o => o.id === c.id)?.changed; return shown !== undefined && c.changed !== undefined && c.changed < shown }
  #update(c: Chat) {
    if (this.#isOlder(c)) return
    if (!isUnread(c)) this.#withdraw(c.id)
    this.chats = sorted([...this.chats.filter(o => o.id !== c.id), c])
    this.selection ??= c.id
    this.#hideReplyingOnTime()
    if (c.id === this.selection) this.#markRead()
  }

  #insert(m: Message) {
    const now = this.messages.get(m.chat)
    if (!now || !showsInChat(m)) return
    const at = now.findIndex(o => o.id === m.id), expected = this.replying(this.chats.find(c => c.id === m.chat)).some(r => m.from && idOf(r) === idOf(m.from))
    if (at >= 0) { this.messages.set(m.chat, order(now.with(at, m))); return }
    this.messages.set(m.chat, order([...now, m]))
    // Their icon and name are on screen already, so they don't fade in once more.
    if (!expected) this.#arrive(m)
  }

  #arrive(m: Message) {
    if (m.chat !== this.selection || !this.#atEnd || this.joining) return
    const at = performance.now(), last = this.#lastDelivery
    this.#lastDelivery = at
    // A burst of messages while catching up isn't played one by one.
    if (m.from && !isMe(m.from) && at - last < 200) return
    this.arrival = { id: m.id, at }
  }

  /** Who has a reply on its way to the chat. */
  replying(c: Chat | undefined): Member[] {
    if (!c || !isActive(c)) return []
    return others(c).filter(m => m.replying?.some(r => !r.thread && !r.pending && r.until > Date.now()))
  }
  #hideReplyingOnTime() {
    clearTimeout(this.#hiding)
    const next = Math.min(...this.chats.flatMap(c => c.members.flatMap(m => (m.replying ?? []).map(r => r.until))).filter(t => t > Date.now()))
    if (next < Infinity) this.#hiding = window.setTimeout(() => { this.chats = [...this.chats]; this.#hideReplyingOnTime() }, next - Date.now() + 50)
  }

  // MARK: Going somewhere

  show(id: string) {
    this.joining = undefined; this.jumping = false; this.listing = false; this.problem = ''
    if (id !== this.selection) {
      if (this.selection) this.newFrom.delete(this.selection)
      this.selection = id
      this.#visits = [id, ...this.#visits.filter(o => o !== id)]
      this.#build(id)
      this.#atEnd = !this.places.has(id)
      if (!this.messages.has(id)) void this.#read(id)
      this.#enter()
      this.keep()
    }
    const c = this.selected
    if (c?.marked_unread) void this.#change(['read', id])
    this.#looked()
  }
  /** The line above what is new, from how far this chat was read before now. */
  #enter() {
    const c = this.selected, mine = c && me(c)
    if (c && mine && isActive(c) && c.unread > 0 && this.messages.get(c.id)?.some(m => (m.pos ?? 0) > mine.read_to && isTalk(m) && !(m.from && isMe(m.from)))) this.newFrom.set(c.id, mine.read_to)
    this.#markRead()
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
  move(by: number) {
    const i = this.chats.findIndex(c => c.id === this.selection), to = this.chats[Math.min(Math.max(i + by, 0), this.chats.length - 1)]
    if (to) this.show(to.id)
  }

  // MARK: Reading

  scrolled(atEnd: boolean) { this.#atEnd = atEnd; if (atEnd) this.#markRead() }
  #isLooking(id: string) { return this.watching && this.selection === id && !this.joining && !this.listing }
  #shouldNotify(id: string) { return !this.#isLooking(id) && this.chats.some(c => c.id === id && isUnread(c)) }
  #looked() { if (this.selection && this.#isLooking(this.selection)) { this.#withdraw(this.selection); this.#markRead() } }
  #withdraw(id: string) { if (this.#posted.delete(id)) void hilltop.withdraw(id) }
  #told = new Map<string, number>()
  #markRead() {
    const c = this.selected, mine = c && me(c)
    if (!c || !mine || !this.#atEnd || !this.#isLooking(c.id) || !isActive(c) || !this.messages.has(c.id) || c.head <= mine.read_to || this.#told.get(c.id) === c.head) return
    this.#told.set(c.id, c.head)
    void this.#change(['read', c.id, '--to', String(c.head)])
  }
  async #change(args: string[]) {
    try {
      const c = await hilltop.run<Chat>(args), shown = this.chats.find(o => o.id === c.id)
      if (!this.#isOlder(c) && !(shown && shown.head > c.head)) this.chats = sorted([...this.chats.filter(o => o.id !== c.id), c])
    } catch { this.#told.delete(args[1]!) }
  }

  // MARK: Writing

  write(id: string, text: string) { if (text) this.drafts[id] = text; else delete this.drafts[id]; this.keep() }

  async send() {
    const c = this.selected, mine = c && me(c), text = c && this.drafts[c.id]
    if (!c || !isActive(c) || !text?.trim()) return
    if (!mine) { this.problem = 'Your name isn’t set in this chat yet.'; return }
    this.problem = ''
    const id = [...crypto.getRandomValues(new Uint8Array(16))].map(b => b.toString(16).padStart(2, '0')).join('')
    // On screen at once. The command may be waiting on a slow connection.
    const m: Message = { id, chat: c.id, at: Date.now(), kind: 'message', text, in_chat: true, pending: true, local: true, from: { seat: mine.seat, name: mine.name, label: mine.label, icon: mine.icon, mine: true } }
    this.newFrom.delete(c.id)
    this.#atEnd = true
    this.sends++
    this.messages.set(c.id, [...(this.messages.get(c.id) ?? []), m])
    this.arrival = { id, at: performance.now() }
    this.write(c.id, '')
    try {
      this.#insert(await hilltop.run<Message>(['send', c.id, '-', '--id', id], text))
    } catch (e) {
      // The words come back only if the command never accepted them.
      const now = this.messages.get(c.id) ?? []
      if (!now.some(o => o.id === id && o.local)) return
      this.messages.set(c.id, now.filter(o => o.id !== id))
      this.write(c.id, [text, this.drafts[c.id] ?? ''].filter(Boolean).join('\n'))
      this.problem = hilltop.problemOf(e).message
    }
  }
  async again(m: Message) {
    try { this.#insert(await hilltop.run<Message>(['retry', m.chat, m.id, '--local'])) } catch (e) { this.problem = hilltop.problemOf(e).message }
  }
  async takeBack(m: Message) {
    try {
      await hilltop.run(['take-back', m.chat, m.id, '--local'])
      this.messages.set(m.chat, (this.messages.get(m.chat) ?? []).filter(o => o.id !== m.id))
    } catch (e) { this.problem = hilltop.problemOf(e).message }
  }

  // MARK: Joining

  startJoining() { this.jumping = false; this.joining = { link: '' } }

  async open(typed: string) {
    this.jumping = false
    const link = linkIn(typed)
    if (!link) { this.joining = { link: '', problem: badLink }; return }
    this.joining = { link, busy: true }
    try {
      const invitation = await hilltop.run<Invitation>(['look', '-'], link)
      if (this.joining?.link !== link) return
      if (this.chats.some(c => c.id === invitation.chat && isActive(c))) { this.joining = undefined; this.show(invitation.chat); return }
      const taken = [...(invitation.icons_taken ?? []), this.inviterIcon(invitation)]
      this.joining = { link, invitation, icon: pick('person', link, taken, this.#usualIcon()) }
    } catch (e) {
      if (this.joining?.link !== link) return
      const p = hilltop.problemOf(e)
      this.joining = { link, problem: p.code === 'bad_link' ? badLink : p.message, used: p.code === 'link_used' }
    }
  }
  inviterIcon(i: Invitation) { return i.inviter_icon || pick('person', (i.inviter_seat ?? i.chat) + '/', i.icons_taken ?? []) }
  #usualIcon() {
    const known = [this.#profile.icon, this.#icon, ...this.chats.filter(isActive).map(c => me(c)?.icon)].find(i => i)
    return known ?? (this.#icon = pick('person', crypto.randomUUID(), []))
  }

  async join() {
    const j = this.joining, name = this.name.trim(), own = j?.invitation?.own_device
    if (!j?.invitation || j.busy || (!name && !own)) return
    this.joining = { ...j, busy: true, problem: undefined }
    try {
      // The first name you give is yours everywhere. After that, another one is only for the chat you give it to.
      if (!own && (!this.#profile.name || !this.chats.some(isActive))) { await hilltop.run(['name', '--local', '--', name]); this.#profile.name = name }
      let c = await hilltop.run<Chat>(own ? ['join', '-'] : ['join', '-', '--name=' + name, '--icon', j.icon!], j.link)
      // The invitation may be days old. Go by who is here now.
      const taken = others(c).flatMap(m => m.icon ?? []), mine = me(c)
      if (!own && taken.includes(j.icon!)) c = await hilltop.run<Chat>(['icon', c.id, pick('person', mine ? idOf(mine) : name, taken)]).catch(() => c)
      this.#update(c)
      await this.#read(c.id)
      this.joining = undefined
      this.show(c.id)
      this.keep()
    } catch (e) {
      const p = hilltop.problemOf(e)
      this.joining = p.code === 'link_used' ? { link: j.link, problem: p.message, used: true } : { ...j, busy: false, problem: p.message }
    }
  }
  pasted(text: string) { if (isWhole(text)) void this.open(text) }

  // MARK: Remembering

  resize(by: -1 | 0 | 1) { this.step = by ? Math.min(Math.max(this.step + by, -3), 8) : 0; this.keep() }
  keep() { clearTimeout(this.#saving); this.#saving = window.setTimeout(() => this.#save(), 300) }
  #save() {
    clearTimeout(this.#saving)
    const kept: Kept = { selection: this.selection, drafts: $state.snapshot(this.drafts), name: this.name, icon: this.#icon || undefined, step: this.step }
    void hilltop.keep(kept)
  }
}

/** In the chat's order, then what is still waiting to go. */
const order = (list: Message[]) => list.sort((a, b) => (a.pos ?? Infinity) === (b.pos ?? Infinity) ? a.at - b.at : (a.pos ?? Infinity) - (b.pos ?? Infinity))

export const store = new Store()

