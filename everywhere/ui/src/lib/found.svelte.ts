import { tick } from 'svelte'
import { matching, type Found } from './found'
import * as hilltop from './hilltop'
import { info } from './info.svelte'
import { withoutFoundMessage } from './live'
import { store } from './store.svelte'

/** The field above the chats, and what it finds. The same as Found.swift. */
class Search {
  #words = $state('')
  #found = $state.raw<Found>()
  /** Why messages can't be searched. */
  problem = $state('')
  /** What the arrow keys chose. */
  #picked = $state<string>()
  /** Goes up each time the field should take the keyboard. */
  asked = $state(0)
  /** The list was only icons before the search. */
  #unfolded = false
  #asking = 0

  query = $derived(this.#words.trim())
  /** Every chat, or those whose name or people match. */
  chats = $derived(this.query ? store.chats.filter(c => matching(c, this.query, c.group_title ?? store.groupOf(c)?.title)) : store.chats)
  /** Nothing before the first answer. A chat that has gone takes what was found in it along. */
  messages = $derived(this.query ? this.#found?.messages.filter(m => store.chats.some(c => c.id === m.chat)) : undefined)
  /** There are older ones. */
  more = $derived(!!this.#found?.more)
  /** Everything the arrow keys go through, from top to bottom. */
  picks = $derived([...this.chats, ...this.messages ?? []].map(o => o.id))
  /** Where Enter goes. The first one, until you choose another. */
  pick = $derived(this.query ? this.#picked && this.picks.includes(this.#picked) ? this.#picked : this.picks[0] : undefined)

  get words() { return this.#words }
  set words(words: string) {
    const was = this.query
    this.#words = words
    if (this.query !== was) this.#look()
  }
  /** Asks once typing rests for a moment. What was found stays until the next answer, so the list doesn't blink. */
  #look() {
    clearTimeout(this.#asking); this.#picked = undefined
    const query = this.query
    if (!query) { this.#found = undefined; this.problem = ''; return }
    const asking = this.#asking = window.setTimeout(async () => {
      let found: Found | undefined, problem = ''
      try { found = await hilltop.run<Found>(['search', '-', '--local'], query) } catch (e) { problem = hilltop.problemOf(e).message }
      if (asking === this.#asking && query === this.query) { this.#found = found; this.problem = problem }
    }, 120)
  }

  /** The field takes the keyboard, and shows itself if only the icons did. */
  begin(alone: boolean) {
    if (store.phase !== 'ready' || !store.chats.length || store.joining) return
    store.helping = false; store.menu = undefined
    if (alone) { store.starting = false; store.listing = true } else if (store.collapsed) { store.collapsed = false; this.#unfolded = true }
    // Whatever closes for this gives the keyboard back first.
    void tick().then(() => this.asked++)
  }
  /** Clears the field. The keyboard goes back to the message box, or to nothing in a chat that has none. */
  end() { (document.activeElement as HTMLElement | null)?.blur(); this.clear(); store.asked++ }
  clear() {
    this.words = ''
    if (this.#unfolded) { this.#unfolded = false; store.collapsed = true }
  }
  /** Drops a deleted message from open search results immediately. */
  forget(chatId: string, messageId: string) { this.#found = withoutFoundMessage(this.#found, chatId, messageId) }

  choose(id?: string) { this.#picked = id }
  /** On to the next, or back. It stops at the ends. */
  move(by: number) { if (this.pick) this.#picked = this.picks[Math.min(Math.max(this.picks.indexOf(this.pick) + by, 0), this.picks.length - 1)] }
  open(id = this.pick) {
    const m = this.messages?.find(m => m.id === id)
    if (!m) { if (id) { this.end(); store.openFromList(id) } return }
    // The results stay, since the next one may be the right one.
    this.#picked = id; info.close()
    void store.go(m, m.words.find(w => w.match)?.text ?? m.files?.[0])
  }
}
export const search = new Search()
