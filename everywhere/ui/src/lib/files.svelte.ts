import { android } from './phone'
import { SvelteMap, SvelteSet } from 'svelte/reactivity'
import { sharePlace } from './chats'
import { isPicture, waitsToBeAsked, type Viewing } from './files'
import * as hilltop from './hilltop'
import { bytes } from './ink'
import type { Attachment, Frame, Message, Progress, WaitingFile } from './types'

/** `loading` has no `done` until it is known how far. `failed` can be tried again, and with `gone` that wouldn't help. */
export type State = { kind: 'loading'; done?: number } | { kind: 'failed' | 'gone'; why: string }
interface Want { file: Attachment; message: Message; asked: boolean }

const most = 30, atOnce = 3
export const newID = () => [...crypto.getRandomValues(new Uint8Array(16))].map(b => b.toString(16).padStart(2, '0')).join('')

/** Pictures and files on their way in and out, the way FileShelf.swift and ChatStore+Files.swift have them. */
class Files {
  /** What waits in each message box, by place. */
  waiting = $state.raw<Record<string, WaitingFile[]>>({})
  /** How many are still being copied into each. */
  adding = new SvelteMap<string, number>()
  choosing = new SvelteSet<string>()
  states = new SvelteMap<string, State>()
  /** The address of each picture that can be drawn. */
  shown = new SvelteMap<string, string>()
  /** Your own files on their way out, from 0 to 1. */
  sending = new SvelteMap<string, number>()
  /** Just saved, for a moment. */
  saved = new SvelteSet<string>()
  viewing = $state.raw<Viewing>()
  movie = $state.raw<{ file: Attachment; message: Message }>()
  /** Where files are being dragged over, by place. */
  over = $state<string>()

  /** What the store does when something here changes, and what it says when a file couldn't be added. */
  keep = () => {}
  refused = (_place: string, _why: string) => {}
  /** Adds one after another, so they stay in order. */
  #copying = new Map<string, Promise<void>>()
  /** Goes up when someone stops adding. What was on its way then isn't wanted. */
  #turn = new Map<string, number>()
  #onTheWay = new Map<string, Set<string>>()
  #refusals = new Map<string, number>()
  #queue: Want[] = []
  #running = 0
  #visible = new Map<string, number>()
  #offline = new Map<string, Want>()
  /** Goes up when someone signs out. Nothing that arrives after that is kept. */
  #signedOut = 0

  async begin(kept: Record<string, WaitingFile[]> = {}) {
    hilltop.onComing(p => { if (this.states.get(p.file)?.kind === 'loading') this.states.set(p.file, { kind: 'loading', done: fraction(p) }) })
    const place = (o: hilltop.Over) => o.in ? document.elementFromPoint(o.x, o.y)?.closest<HTMLElement>('[data-takes]')?.dataset.takes : undefined
    hilltop.onOver(o => (this.over = place(o)))
    hilltop.onDropped(o => { this.over = undefined; const to = place(o); if (to && o.paths?.length) this.attach(to, o.paths) })
    const all = await hilltop.stillWaiting(Object.values(kept).flat()).catch(() => []), here = new Map(all.map(f => [f.id, f]))
    this.waiting = Object.fromEntries(Object.entries(kept).map(([to, list]) => [to, list.flatMap(f => here.get(f.id) ?? [])] as const).filter(([, list]) => list.length))
  }

  // MARK: What waits in a message box

  in(place: string): WaitingFile[] { return this.waiting[place] ?? [] }
  has(place: string) { return this.in(place).length > 0 || (this.adding.get(place) ?? 0) > 0 }
  set(place: string, list: WaitingFile[]) {
    const { [place]: _, ...rest } = this.waiting
    this.waiting = list.length ? { ...rest, [place]: list } : rest
    this.keep()
  }

  /** Adds files to the message being written. They are copied now, so it doesn't matter what happens to them afterwards. */
  attach(place: string, paths: (string | { frame: Frame; canvas: HTMLCanvasElement })[] | Promise<string[] | null>) {
    const before = this.#copying.get(place), turn = this.#turn.get(place) ?? 0, was = this.#signedOut, count = Array.isArray(paths) ? paths.length : 1
    if (!count) return
    const add = (n: number) => this.adding.set(place, Math.max(0, (this.adding.get(place) ?? 0) + n)), current = () => (this.#turn.get(place) ?? 0) === turn && was === this.#signedOut
    add(count)
    const work = (async () => {
      await before
      const all = await Promise.resolve(paths).catch(() => null) ?? []
      if (current()) add(all.length - count)
      for (const path of all) {
        if (!current()) return
        const id = newID(), going = this.#onTheWay.get(place) ?? new Set()
        this.#onTheWay.set(place, going.add(id))
        try {
          if (this.in(place).length >= most) throw new hilltop.Problem('too_many', `Send up to ${most} files at a time.`)
          const file = typeof path === 'string' ? await hilltop.takeIn(id, path)
            : { ...await hilltop.takeFrame(id, await bytes(path.canvas)), frame: path.frame }
          if (!current()) { void hilltop.letGo([id]); return }
          if (file.url) await ready(file.url)
          this.set(place, [...this.in(place), file])
        } catch (e) {
          if (!current()) return
          this.#refusals.set(place, (this.#refusals.get(place) ?? 0) + 1)
          this.refused(place, hilltop.problemOf(e).message)
        } finally { going.delete(id) }
        if (current()) add(-1)
      }
    })()
    this.#copying.set(place, work)
  }
  async choose(place: string, source?: string) {
    this.choosing.add(place)
    const paths = await hilltop.choose(source).catch(() => null)
    this.choosing.delete(place)
    if (paths?.length) this.attach(place, paths)
  }

  /** Files and pictures go in the tray. Anything else is pasted as words, and then this is false. */
  paste(place: string, data: DataTransfer): boolean {
    const kinds = [...data.types]
    // WebKit says that there are addresses but not which, when they are files.
    const files = kinds.includes('text/uri-list') && !data.getData('text/uri-list'), picture = kinds.includes('Files') && noWords(data.getData('text/plain'))
    if (files || picture) this.attach(place, hilltop.pastedFiles(picture))
    return files || picture
  }
  /** The same from a menu, where the page isn't told what there is. Gives the words, when it's words. */
  async pasteFrom(place: string): Promise<string> {
    const words = await hilltop.pasted(), found = await hilltop.pastedFiles(noWords(words)) ?? []
    this.attach(place, found)
    return found.length ? '' : words
  }

  /** Leaves out what is still on its way into a message box. What is there already stays. */
  stopAdding(place: string) {
    this.#turn.set(place, (this.#turn.get(place) ?? 0) + 1)
    void hilltop.letGo([...this.#onTheWay.get(place) ?? []])
    this.adding.delete(place); this.#copying.delete(place)
  }
  detach(place: string, file: WaitingFile) {
    this.set(place, this.in(place).filter(f => f.id !== file.id))
    void hilltop.letGo([file.id])
  }
  /** Whether everything that was being added is there. If something turns out not to go, the words wait too, and you decide. */
  async settled(place: string): Promise<boolean> {
    const before = this.#refusals.get(place) ?? 0
    await this.#copying.get(place)
    return (this.#refusals.get(place) ?? 0) === before
  }
  /** They are in the conversation now. The picture there may still be this one for a moment. */
  sent(files: WaitingFile[]) { if (files.length) setTimeout(() => void hilltop.letGo(files.map(f => f.id)), 15_000) }
  /** Its chat was deleted. In one you left, what waits stays. */
  forgetChat(id: string) {
    for (const [place, list] of Object.entries(this.waiting)) if (place.split('/')[0] === id) { this.set(place, []); void hilltop.letGo(list.map(f => f.id)) }
  }

  /** Lets go of what waits for chats that aren't here any more, as when the command signed out while Hilltop was closed. Someone who had none yet keeps what they were given. */
  async only(chats: string[], hadSome: boolean) {
    if (!chats.length && hadSome) { await this.clear(); return }
    for (const id of new Set(Object.keys(this.waiting).map(place => place.split('/')[0]!))) if (id !== sharePlace && !chats.includes(id)) this.forgetChat(id)
  }
  /** Signing out. Nothing somebody sent or was about to send stays, here or on disk. */
  async clear() {
    this.#signedOut++
    this.waiting = {}; this.viewing = this.movie = undefined; this.over = undefined; this.#queue = []
    for (const kept of [this.adding, this.states, this.shown, this.sending, this.saved, this.#copying, this.#turn, this.#onTheWay, this.#refusals, this.#visible, this.#offline]) kept.clear()
    await hilltop.forgetFiles().catch(() => {})
  }

  // MARK: Pictures on screen

  /** Three at a time, and what came on screen last goes first. */
  show(file: Attachment, message: Message, asked = false) {
    if (this.shown.has(file.id) || message.local || file.gone || !asked && waitsToBeAsked(file)) return
    const state = this.states.get(file.id)?.kind
    if (state === 'loading' || state === 'gone') return
    this.states.set(file.id, { kind: 'loading' })
    this.#queue.push({ file, message, asked })
    this.#next()
  }
  appear(file: Attachment, message: Message) { this.#visible.set(file.id, (this.#visible.get(file.id) ?? 0) + 1); this.show(file, message) }
  leave(file: Attachment) { const n = (this.#visible.get(file.id) ?? 1) - 1; if (n) this.#visible.set(file.id, n); else this.#visible.delete(file.id) }
  #next() {
    while (this.#running < atOnce && this.#queue.length) {
      const want = this.#queue.pop()!, id = want.file.id
      if (!want.asked && !this.#visible.has(id)) { this.states.delete(id); continue }
      this.#running++
      const was = this.#signedOut
      void (async () => {
        try {
          const { url } = await hilltop.pictureOf(want.message.chat, want.message.id, id, false)
          await ready(url)
          if (was === this.#signedOut) { this.shown.set(id, url); this.states.delete(id) }
        } catch (e) { if (was === this.#signedOut) this.#fail(want, e) }
        this.#running--
        this.#next()
      })()
    }
  }
  #fail(want: Want, e: unknown) {
    const p = hilltop.problemOf(e)
    this.states.set(want.file.id, { kind: p.code === 'file_gone' || p.code === 'no_picture' ? 'gone' : 'failed', why: p.message })
    if (p.code === 'offline') this.#offline.set(want.file.id, want)
  }
  /** The connection is back. Pictures on screen are fetched again. A file is yours to ask for again, so it shows its size instead of what went wrong. */
  tryAgain() {
    const again = [...this.#offline.values()]
    this.#offline.clear()
    for (const { file, message } of again) {
      if (isPicture(file)) { if (this.#visible.has(file.id)) this.show(file, message, true) } else if (this.states.get(file.id)?.kind === 'failed') this.states.delete(file.id)
    }
  }

  // MARK: Your own, on the way out

  progress(p: Progress) { this.sending.set(p.file, fraction(p)) }
  /** Whether the files of a message are all there. It then goes at once, or after the ones you sent before it. */
  areSent(m: Message) { return m.files?.every(f => (this.sending.get(f.id) ?? 0) >= 1) ?? false }
  arrived(m: Message) { if (m.pos !== undefined) for (const f of m.files ?? []) this.sending.delete(f.id) }

  // MARK: Opening, saving and handing out

  async #do(file: Attachment, message: Message, act: () => Promise<unknown>): Promise<boolean> {
    if (this.states.get(file.id)?.kind === 'loading') return false
    this.states.set(file.id, { kind: 'loading' })
    const was = this.#signedOut
    try { await act(); this.states.delete(file.id); return true } catch (e) { if (was === this.#signedOut) this.#fail({ file, message, asked: true }, e); return false }
  }
  open(file: Attachment, message: Message) {
    if (file.video) this.movie = { file, message }
    else void this.#do(file, message, () => hilltop.openFile(message.chat, message.id, file.id))
  }
  share(file: Attachment, m: Message) { return this.#do(file, m, () => hilltop.shareFile(m.chat, m.id, file.id)) }
  copy(file: Attachment, m: Message) { return this.#do(file, m, () => hilltop.copyFile(m.chat, m.id, file.id, isPicture(file))) }
  async save(file: Attachment, m: Message) {
    if (!await this.#do(file, m, () => hilltop.saveFile(m.chat, m.id, file.id))) return
    this.saved.add(file.id)
    setTimeout(() => this.saved.delete(file.id), 2000)
  }
  /** What someone can do with it, for a menu. */
  choices(file: Attachment, m: Message, open?: () => void) {
    if (m.local || file.gone) return []
    return [
      { name: 'Open', go: open ?? (() => void this.open(file, m)) },
      ...(android ? [{ name: 'Share', go: () => void this.share(file, m) }] : []),
      { name: 'Save to Downloads', go: () => void this.save(file, m) },
      { name: 'Copy', go: () => void this.copy(file, m) },
    ]
  }
}

/** Words win over a picture, because a spreadsheet or a web page copies a picture of itself too. A picture copied in a browser brings its own address along. */
const noWords = (words: string) => !words.trim() || /^[a-z][a-z0-9+.-]*:\S+$/i.test(words.trim())
const fraction = (p: Progress) => p.total > 0 ? Math.min(Math.max(p.done / p.total, 0), 1) : 1
/** Loaded, so that it's there at once when it is drawn. */
export async function ready(url: string) {
  const im = new Image()
  im.src = url
  await im.decode().catch(() => {})
}

export const files = new Files()
