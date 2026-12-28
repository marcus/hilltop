// Which links open, where they go, and what they are called. The same as Links.swift and LinkName.swift.

const parsed = (address: string) => { try { return new URL(address) } catch { return undefined } }

/** Only an ordinary web or mail address. Anything else could start something on this computer. */
export function opens(address: string): boolean {
  const u = parsed(address)
  return u?.protocol === 'mailto:' || (u !== undefined && /^https?:\/\/[^/]/i.test(address.trim()) && u.hostname !== '')
}

/** What someone typed, as an address. */
export function addressIn(typed: string): string | undefined {
  if (!typed || typed.length > 4000 || /\s/.test(typed)) return
  if (/^[a-z][a-z0-9+.-]*:/i.test(typed) && opens(typed)) return typed
  if (/^[^@/:]+@[^@/:]+$/.test(typed)) return 'mailto:' + typed
  if (typed.includes('://')) return
  const host = parsed('https://' + typed)?.hostname
  return host && (host === 'localhost' || (host.includes('.') && (/[a-z]$/i.test(host) || host.split('.').length === 4))) ? 'https://' + typed : undefined
}

/** It's nothing but an address, as when a copied link is pasted. */
export const isAddress = (text: string) => /^[a-z][a-z0-9+.-]*:/i.test(text.trim()) && addressIn(text.trim()) !== undefined

export const shown = (address: string) => address.replace(/^mailto:/, '')
export const isGitHub = (address: string) => ['github.com', 'www.github.com'].includes(parsed(address)?.hostname ?? '')

const endings = new Set(`astro bat bash c cc cfg clj conf cpp cs css csv dart diff env erl ex exs fish go gradle graphql h hbs hpp hs html ini ipynb java jpg jpeg js json jsonl jsx kt kts less
  lock log lua m md mdx mjs mk mm mod nix patch pdf php pl plist png proto ps1 py r rb rs rst sass scala scss sh sql sum svelte svg swift tex tf toml ts tsx txt vue webp
  xcconfig xml yaml yml zig zsh`.split(/\s+/))
const isFile = (name: string) => { const dot = name.lastIndexOf('.'); return dot <= 0 || endings.has(name.slice(dot + 1).toLowerCase()) }

/** The name of a page on GitHub, from its address alone. Nobody who reads a message visits its links by reading, because that would tell the site who is looking. */
export function nameOf(address: string): string | undefined {
  const m = address.match(/^https:\/\/(?:www\.)?github\.com\/([^?#]*)(?:#(.*))?$/i)
  if (!m || address.includes('?')) return
  const path = m[1]!.split('/'), mark = m[2], [owner, project, kind, id] = path
  if (path.length < 4 || !path.every(p => /^[A-Za-z0-9\-_.+@~]+$/.test(p) && p !== '.' && p !== '..') || owner!.includes('.') || !isFile(project!)) return
  if (kind === 'pull' || kind === 'issues' || kind === 'discussions') {
    if (!/^\d{1,9}$/.test(id!)) return
    const name = `${project} #${id}`
    if (path.length === 4) return mark === undefined ? name : /^(issuecomment-|discussion_r|discussioncomment-|pullrequestreview-)\d+$/.test(mark) ? name + ' (comment)' : undefined
    return kind === 'pull' && path.length === 5 && path[4] === 'files' && mark === undefined ? name + ' (files)' : undefined
  }
  if (kind === 'commit') return path.length === 4 && mark === undefined && /^[0-9a-f]{7,40}$/.test(id!) ? `${project} ${id!.slice(0, 7)}` : undefined
  if (kind === 'blob') {
    const file = path.at(-1)!
    if (path.length < 5 || !isFile(file)) return
    if (mark === undefined) return file
    const ends = mark.match(/^L(\d+)(?:C\d+)?(?:-L(\d+)(?:C\d+)?)?$/)
    return ends ? `${file}:${ends[1]}${ends[2] ? '-' + ends[2] : ''}` : undefined
  }
}

const place = (address: string) => { const u = parsed(address); return u?.protocol === 'mailto:' ? shown(address).split('?')[0]!.toLowerCase() : u?.hostname.toLowerCase() }
const files = new Set('c cpp css csv go h html java jpg js json jsx log md pdf png rb sql swift toml ts tsx txt xml yaml yml'.split(' '))

/** The place a word names, if it names one. `main.go` and `e.g.` don't. */
function named(word: string): string | undefined {
  word = word.replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, '')
  const to = addressIn(word), found = to && place(to), last = found?.split('.').at(-1)
  if (!found || !last) return
  if (word.includes('/') || word.includes('@')) return found
  return /^\d+$/.test(last) || (last.length > 1 && !files.has(last)) ? found : undefined
}

/** Words that name one place while the link goes to another. Gives where it really goes. */
export function differs(words: string, address: string): string | undefined {
  const real = place(address), bare = (s: string) => s.replace(/^www\./, '')
  if (!real) return
  if (!isGitHub(address) && /^\s*[\w.-]+ (#\d+( \((comment|files)\))?|[0-9a-f]{7})\s*$|^\s*[\w.+@-]+:\d+(-\d+)?\s*$/.test(words)) return real
  return words.split(/\s+/).map(named).some(n => n && bare(n) !== bare(real)) ? real : undefined
}
