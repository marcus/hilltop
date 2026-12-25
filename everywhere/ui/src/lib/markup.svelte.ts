import { SvelteMap } from 'svelte/reactivity'
import { isActive, parts, placeOf, threadOf } from './chats'
import type { Viewing } from './files'
import { files, newID, ready } from './files.svelte'
import * as hilltop from './hilltop'
import { piecesOf, stillOf } from './ink'
import { Marker } from './marker'
import { isPlain, readMarkup, sameMarkup, written, type Markup, type Size } from './marks'
import { after, follow, goOn, sent } from './numbered'
import { store } from './store.svelte'
import type { Attachment, Message, WaitingFile } from './types'

/** A picture being drawn on, over everything else in the window. The same as MarkingUp in ChatStore+MarkUp.swift. */
export class Opened {
  /** The message box it waits in. */
  place: string
  /** Hilltop's copy. One made from a sent picture joins the message box with its first mark. */
  file = $state.raw<WaitingFile>()
  /** The picture somebody sent, if this is a copy of one. */
  sent?: Viewing
  /** Where it was in the window, to grow from there. */
  from?: DOMRect
  /** Its size as it shows now, in pixels. */
  shape = $state.raw<Size>({ w: 1, h: 1 })
  /** Stands in until the picture itself is here. */
  still?: string
  picture = $state<string>()
  marker = $state.raw<Marker>()
  problem = $state<string>()
  /** The last marks couldn't be written down. It goes when they can. */
  unkept = $state<string>()
  /** Everything on it is kept, in the list and in the message box. */
  isSettled = false
  saved: Markup = { marks: [] }
  keeping: Promise<unknown> = Promise.resolve()
  constructor(place: string, shape: Size, from?: DOMRect, still?: string, file?: WaitingFile, sent?: Viewing) { this.place = place; this.shape = shape; this.from = from; this.still = still; this.file = file; this.sent = sent }
  /** There is something on it that wasn't sent with it. */
  get isMarked() { return !!this.marker && !isPlain(this.marker.markup) }
}

export const canMarkUp = (f: WaitingFile) => (f.width ?? 0) * (f.height ?? 0) > 0
export const isMarked = (f: WaitingFile) => !!f.marks || !!f.unkept
const most = 30, name = (f: WaitingFile) => f.name

class MarkingUp {
  open = $state.raw<Opened>()
  /** The line where the list for the numbers begins, by place. */
  lists: Record<string, number> = {}
  /** What a picture looks like until the file with its marks has been made. */
  stills = new SvelteMap<string, string>()
  #goesOn = new Map<string, number>()
  #drawing = new Map<string, Promise<void>>()

  // MARK: Opening

  /** Opens a picture that waits in a message box. */
  waiting(file: WaitingFile, place: string, from?: DOMRect) {
    if (this.open || !canMarkUp(file) || !files.in(place).some(f => f.id === file.id)) return
    const opened = this.open = new Opened(place, { w: file.width!, h: file.height! }, from ?? tileOf(file.id)?.getBoundingClientRect(), this.stills.get(file.id) ?? file.url, file)
    void this.#read(file, opened)
  }
  /** Opens a copy of a picture in a message. The copy waits in a reply in that message's thread, once there is something on it. */
  async sent(file: Attachment, message: Message, still?: string, from?: DOMRect) {
    if (this.open || !this.canMarkUp(file, message)) return
    const opened = this.open = new Opened(placeOf(message.chat, threadOf(message)), { w: file.width ?? 1, h: file.height ?? 1 }, from, still, undefined, files.viewing)
    try {
      const copy = await hilltop.takeSent(newID(), message.chat, message.id, file.id)
      if (this.open !== opened) { void hilltop.letGo([copy.id]); return }
      opened.file = copy
      await this.#read(copy, opened)
    } catch (e) { opened.problem = hilltop.problemOf(e).message }
  }
  canMarkUp(file: Attachment, m: Message) {
    return !!file.picture && !file.gone && !m.local && !!store.selected && isActive(store.selected) && files.in(placeOf(m.chat, threadOf(m))).length < most
  }
  /** The last one waiting where you are writing. */
  get last(): [WaitingFile, string] | undefined {
    const chat = store.selection
    if (!chat || !store.selected || !isActive(store.selected)) return
    for (const place of [placeOf(chat, store.thread), chat]) { const file = files.in(place).findLast(canMarkUp); if (file) return [file, place] }
  }

  async #read(file: WaitingFile, opened: Opened) {
    try {
      const { url, width, height, marks } = await hilltop.markUp(file)
      let saved: Markup = { marks: [] }
      if (marks) try { saved = readMarkup(marks) } catch { throw new hilltop.Problem('no_marks', 'Hilltop can’t read the marks on this picture. They haven’t been changed.') }
      await ready(url)
      if (this.open !== opened) return
      const marker = new Marker({ w: width, h: height }, file.unkept ? readMarkup(JSON.stringify(file.unkept)) : saved)
      const before = files.in(opened.place), at = before.findIndex(f => f.id === file.id)
      marker.first = 1 + before.slice(0, at < 0 ? undefined : at).reduce((n, f) => n + (f.marks?.numbers.length ?? 0), 0)
      opened.saved = saved; opened.picture = url; opened.marker = marker
    } catch (e) { if (this.open === opened) opened.problem = e instanceof hilltop.Problem ? e.message : 'This picture can’t be shown.' }
  }

  // MARK: Keeping what is drawn

  /** Something was drawn, written or taken away. It is on the disk before anything else says so. False if it couldn't be. */
  marked(opened: Opened): Promise<boolean> {
    const now = opened.keeping.then(() => this.#keep(opened))
    opened.keeping = now
    return now
  }
  async #keep(opened: Opened): Promise<boolean> {
    const { marker, file } = opened
    if (!marker || !file) return true
    const now = marker.soFar
    if (sameMarkup(now, opened.saved)) { opened.unkept = undefined; if (file.unkept) this.#change(file.id, opened.place, { unkept: undefined }); this.#follow(opened); return true }
    try {
      await hilltop.keepMarks(file, written(now))
      const was = file.marks ?? { original: file.name, width: file.width ?? 0, height: file.height ?? 0, numbers: [], first: 1, version: 0, drawn: false }, next = { ...file, marks: { ...was, version: was.version + 1, drawn: false }, unkept: undefined }
      if (this.#has(file.id, opened.place)) this.#change(file.id, opened.place, next); else if (this.open === opened) files.set(opened.place, [...files.in(opened.place), next])
      opened.saved = now; opened.isSettled = false; opened.unkept = undefined
    } catch {
      this.#change(file.id, opened.place, { unkept: JSON.parse(written(now)) as object })
      opened.unkept = 'Hilltop couldn’t keep your last marks. Check that your disk isn’t full and try again.'
    }
    this.#follow(opened)
    return !opened.unkept
  }
  #follow(opened: Opened) { opened.file = files.in(opened.place).find(f => f.id === opened.file?.id) ?? opened.file }
  #has(id: string, place: string) { return files.in(place).some(f => f.id === id) }
  #change(id: string, place: string, to: Partial<WaitingFile>) { if (this.#has(id, place)) files.set(place, files.in(place).map(f => f.id === id ? { ...f, ...to } : f)) }

  /**
   * Everything up to now counts: the marks, the list in the message box and the picture that goes. Safe to call at any time. False if
   * the marks couldn't be kept, and then nothing else says that they were.
   */
  async settle(picture?: HTMLImageElement): Promise<boolean> {
    const opened = this.open, marker = opened?.marker
    if (!opened || !marker) return true
    marker.settle()
    if (!await this.marked(opened)) return false
    const { file, place } = opened
    if (opened.isSettled || !file?.marks) return true
    opened.isSettled = true
    if (isPlain(marker.markup)) {
      if (opened.sent) { const was = this.numbers(place); files.set(place, files.in(place).filter(f => f.id !== file.id)); this.#renumber(place, was); this.draw(place); opened.file = { ...file, marks: undefined } } else await this.#putBack(file, place)
    } else {
      const was = this.numbers(place), { w, h } = marker.area
      this.#change(file.id, place, { width: Math.max(Math.round(w), 1), height: Math.max(Math.round(h), 1), marks: { ...file.marks, numbers: marker.numbers } })
      this.#renumber(place, was)
      // The message box shows it at once. The file that goes takes a moment longer.
      const still = picture && await stillOf(picture, marker.markup, marker.first, marker.size, 1200)
      if (still) { await ready(still); this.#show(file.id, still) }
      this.draw(place)
    }
    this.#follow(opened)
    opened.shape = { w: opened.file?.width ?? opened.shape.w, h: opened.file?.height ?? opened.shape.h }
    return true
  }
  #show(id: string, still?: string) {
    const was = this.stills.get(id)
    if (still) this.stills.set(id, still); else this.stills.delete(id)
    if (was) setTimeout(() => URL.revokeObjectURL(was), 1000)
  }

  /** Gone from the screen. */
  async close(opened: Opened) {
    if (this.open !== opened) return
    this.open = undefined
    // Back to writing, unless it was only a look at a picture that was sent.
    if (!files.viewing) store.asked++
    const { file, place } = opened
    if (!file) return
    void hilltop.closeMarkUp(file.id)
    // You left without seeing it said. It waits for you where the picture is.
    if (opened.unkept && this.#has(file.id, place)) files.refused(place, `Hilltop couldn’t keep the marks on ${name(file)}. Check that your disk isn’t full and try again.`)
    // A copy nobody drew on.
    if (!this.#has(file.id, place)) void hilltop.letGo([file.id])
  }
  /** Another chat was opened over it, or Hilltop quits. */
  async leave() { const opened = this.open; if (opened) { await this.settle(); await this.close(opened) } }
  /** Signing out. */
  clear() { this.open = undefined; this.lists = {}; this.#goesOn.clear(); this.#drawing.clear(); for (const id of [...this.stills.keys()]) this.#show(id) }

  /** Takes everything off a waiting picture. */
  async removeMarks(file: WaitingFile, place: string) { if (file.marks) await this.#putBack(file, place); else this.#change(file.id, place, { unkept: undefined }) }
  /** The picture as it came, with nothing on it. */
  async #putBack(file: WaitingFile, place: string) {
    const was = this.numbers(place)
    try {
      await this.#drawing.get(file.id)
      const plain = await hilltop.removeMarks(this.#now(file, place))
      if (plain.url) await ready(plain.url)
      this.#change(file.id, place, { ...plain, marks: undefined, unkept: undefined })
      this.#show(file.id)
      this.#renumber(place, was); this.draw(place)
    } catch (e) { files.refused(place, hilltop.problemOf(e).message) }
  }
  #now(file: WaitingFile, place: string) { return files.in(place).find(f => f.id === file.id) ?? file }

  // MARK: Numbers

  /** All the numbers on what waits in a message box, in order. They carry on from one picture to the next, so 2 means one thing. */
  numbers(place: string) { return files.in(place).flatMap(f => f.marks?.numbers ?? []) }
  takeOut(file: WaitingFile, place: string) { const was = this.numbers(place); files.detach(place, file); this.#renumber(place, was); this.draw(place); this.#show(file.id) }
  #renumber(place: string, was: string[]) {
    let first = 1
    for (const { id, marks } of files.in(place)) {
      if (!marks) continue
      if (marks.first !== first && marks.numbers.length) this.#change(id, place, { marks: { ...marks, first, version: marks.version + 1, drawn: false } })
      first += marks.numbers.length
    }
    const draft = store.drafts[place] ?? '', next = follow(draft, this.lists[place], was, this.numbers(place))
    if (next.draft !== draft) {
      const line = goOn(next.draft, next.at)
      if (line !== undefined) this.#goesOn.set(place, line)
      store.write(place, next.draft)
    }
    this.#list(place, next.at)
  }
  #list(place: string, at?: number) { if (at === undefined) delete this.lists[place]; else this.lists[place] = at }
  /** Someone wrote in a message box. */
  wrote(place: string, old: string | undefined, now: string) { const at = this.lists[place]; if (at !== undefined) this.#list(place, after(at, old, now)) }
  /** The line to go on writing from, once, when the list has just changed. */
  goOn(place: string) { const line = this.#goesOn.get(place); this.#goesOn.delete(place); return line }
  /** A list nobody wrote in isn't sent. */
  says(place: string, draft: string) { return sent(draft, this.lists[place]) }

  // MARK: The files

  /** Draws the marks into the files that go, wherever they have changed. */
  draw(place: string) {
    for (const { id, marks } of files.in(place)) if (marks && !marks.drawn) this.#drawing.set(id, (this.#drawing.get(id) ?? Promise.resolve()).then(() => this.#drawOne(id, place)))
  }
  async #drawOne(id: string, place: string) {
    const file = files.in(place).find(f => f.id === id), marks = file?.marks
    if (!file || !marks || marks.drawn) return
    try {
      const pieces = await piecesOf(readMarkup((await hilltop.marksOf(file)).marks), marks.first, { w: marks.width, h: marks.height }), made = await hilltop.drawMarks(this.#now(file, place), pieces)
      if (made.url) await ready(made.url)
      const now = files.in(place).find(f => f.id === id)
      if (!now?.marks) return
      // More was drawn meanwhile. That has its own turn.
      const isSame = now.marks.version === marks.version
      this.#change(id, place, { name: made.name, path: made.path, url: made.url, size: made.size, ...(isSame && { width: made.width, height: made.height, marks: { ...now.marks, drawn: true } }) })
      if (isSame) { this.#why.delete(id); this.#show(id) }
    } catch (e) { this.#why.set(id, e instanceof hilltop.Problem ? e.message : `Hilltop can’t read the marks on ${name(file)}, so it wasn’t sent. Remove the marks, or take the picture out.`) }
  }
  #why = new Map<string, string>()

  /** Whether every picture that waits shows its marks. One that doesn't stays, because what should be hidden would still be in it. */
  async finish(place: string): Promise<boolean> {
    this.draw(place)
    await Promise.all(files.in(place).map(f => this.#drawing.get(f.id)))
    // One that is being drawn on isn't sent.
    if (this.open?.place === place) return false
    const wrong = (why: string) => { store.wrong(why, parts(place)[1]); return false }, unkept = files.in(place).find(f => f.unkept)
    if (unkept) return wrong(`Hilltop couldn’t keep the marks on ${name(unkept)}, so it wasn’t sent. Open it and press Done to try again, or take the picture out.`)
    const left = files.in(place).find(f => f.marks && !f.marks.drawn)
    return left ? wrong(this.#why.get(left.id) ?? `Hilltop couldn’t finish the marks on ${name(left)}. Check that your disk isn’t full and try again.`) : true
  }
  /** The picture as it looks now, on the clipboard. */
  async copy(opened: Opened) {
    const { marker, file } = opened
    if (marker && file) await hilltop.copyMarked(file, written(marker.soFar), await piecesOf(marker.soFar, marker.first, marker.size)).catch(() => {})
  }
}

export const tileOf = (id: string) => document.querySelector<HTMLElement>(`[data-waits="${id}"]`)
export const markup = new MarkingUp()
