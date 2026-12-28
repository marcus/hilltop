import { files, ready } from './files.svelte'
import * as hilltop from './hilltop'
import { isIn, linked } from './previews'
import type { LinkPreview } from './types'

/** The page behind a link in each message box, the way LinkPreview.swift has it. */
class Previews {
  found = $state.raw<Record<string, LinkPreview>>({})
  /** The links whose preview was taken off, by place. */
  off = $state<Record<string, string>>({})
  /** The video that is playing, in the chat or in a thread. One at a time. */
  playing = $state<string>()
  keep = () => {}
  #before = new Map<string, number>()

  /** What goes with the words in a box, unless it was taken off. */
  at(place: string, words: string): LinkPreview | undefined {
    const p = this.found[place]
    return p && isIn(p.url, words) && this.off[place] !== p.url ? p : undefined
  }
  isOff(place: string, words: string) { return !!this.off[place] && isIn(this.off[place], words) }
  takeOff(place: string) { const p = this.found[place]; if (p) { this.off[place] = p.url; this.keep() } }
  forget(place: string) { const { [place]: _, ...rest } = this.found; this.found = rest; if (this.off[place]) { delete this.off[place]; this.keep() } }
  /** The words came back, because they couldn't be sent. */
  restore(place: string, p?: LinkPreview, off?: string) { if (p) this.found = { ...this.found, [place]: p }; if (off) { this.off[place] = off; this.keep() } }
  clear() { this.found = {}; this.off = {}; this.playing = undefined; this.#before.clear() }

  /** Looks at once for a link that was pasted, and otherwise when the typing pauses. Gives a way to stop. */
  look(place: string, words: string) {
    const typing = Math.abs(words.length - (this.#before.get(place) ?? 0)) < 4
    this.#before.set(place, words.length)
    if (!linked(words)) { if (this.found[place] || this.off[place]) this.forget(place); return }
    let stopped = false
    const ask = async (half: boolean) => {
      const { preview: p } = await hilltop.previewOf(words, half).catch(() => ({ preview: null }))
      if (stopped || !p) return
      if (p.picture && !files.shown.has(p.picture.id)) { const url = `/picture/${p.picture.id}-small`; await ready(url); files.shown.set(p.picture.id, url) }
      if (!stopped) this.found = { ...this.found, [place]: p }
    }
    if (this.off[place] && !this.isOff(place, words)) { delete this.off[place]; this.keep() }
    const first = setTimeout(() => void ask(typing), typing ? 500 : 0)
    // The last word is a whole address if nothing follows it for a while.
    const last = typing ? setTimeout(() => { if (!this.at(place, words)) void ask(false) }, 2000) : undefined
    return () => { stopped = true; clearTimeout(first); clearTimeout(last) }
  }
}

export const previews = new Previews()
