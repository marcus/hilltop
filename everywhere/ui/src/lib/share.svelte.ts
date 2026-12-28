import { android } from './phone'
import { isActive, sharePlace as place } from './chats'
import { files } from './files.svelte'
import { matching } from './found'
import * as hilltop from './hilltop'
import { markup } from './markup.svelte'
import { store } from './store.svelte'

/** Files from another program, such as Open With in a file manager, on their way into a chat. They have a message box of their own until you say which. The same as Sharing.swift. */
class Sharing {
  /** More chats than this get a search field. */
  static few = 8
  #open = $state(false)
  /** Out of the way for now: something else comes first, and then it is back. */
  #aside = $state(false)
  #picked = $state<string>()
  /** The chats you write in most come first. */
  #order = $state.raw<string[]>([])
  search = $state('')
  problem = $state('')
  isSending = $state(false)

  chats = $derived(store.chats.filter(isActive).toSorted((a, b) => this.#rank(a.id) - this.#rank(b.id)))
  hasMany = $derived(this.chats.length > Sharing.few)
  shown = $derived(this.search.trim() ? this.chats.filter(c => matching(c, this.search.trim(), c.group_title ?? store.groupOf(c)?.title)) : this.chats)
  showing = $derived(this.#open && store.phase === 'ready' && !(this.#aside && (!this.chats.length || !!store.joining)))
  /** With one chat there is nothing to pick. One that the search hides isn't picked: nothing goes to a chat you can't see here. */
  chat = $derived(this.chats.length === 1 ? this.chats[0]!.id : this.shown.find(c => c.id === this.#picked)?.id)
  canSend = $derived(!!this.chat && !this.isSending && (files.has(place) || !!this.words.trim()))
  #rank(id: string) { const i = this.#order.indexOf(id); return i < 0 ? Infinity : i }

  get words() { return store.drafts[place] ?? '' }
  set words(words: string) { store.write(place, words) }

  /** What came since the last time, and at the start what was still waiting. */
  async take() {
    if (store.phase !== 'ready') return
    const given = await hilltop.given().catch(() => null) ?? []
    const text = android ? await hilltop.givenText() : ''
    if (text) this.words = [this.words, text].filter(Boolean).join('\n')
    if (given.length || text) { this.problem = ''; files.attach(place, given); files.viewing = undefined; store.menu = undefined; store.helping = false }
    else if (this.#open || !files.has(place) && !(android && this.words)) return
    // A link that was just opened comes before what was still waiting.
    this.#open = true; this.#aside = !given.length && !!store.joining
    try { this.#order = (await hilltop.run<{ id: string }[]>(['chats', '--by-use', '--local'])).map(c => c.id) } catch { /* They stay in the order of the list. */ }
  }
  pick(id?: string) { this.#picked = id }
  move(by: number) {
    const all = this.shown, at = all.findIndex(c => c.id === this.chat)
    if (all.length) this.#picked = all[at < 0 ? 0 : Math.min(Math.max(at + by, 0), all.length - 1)]!.id
  }
  stepAside() { this.#aside = true }
  /** It wasn't sent, and is all here again. */
  back(why: string) { this.problem = why; this.#open = true }
  close() { this.#open = false; this.#picked = undefined; this.search = ''; this.problem = ''; store.asked++ }

  async send() {
    if (!this.canSend) return
    const to = this.chat
    this.isSending = true; this.problem = ''
    try { await store.send(undefined, { picked: to }) } finally { this.isSending = false }
    if (this.problem) this.pick(to)
  }
  cancel() {
    files.stopAdding(place)
    for (const f of files.in(place)) markup.takeOut(f, place)
    store.write(place, '')
    this.close()
  }
  /** Signing out. */
  clear() { store.write(place, ''); this.#open = false; this.#aside = false; this.#picked = undefined; this.search = ''; this.problem = ''; this.#order = [] }
}
export const sharing = new Sharing()
