/** An emoji, its name, other words for it, and 1 when it comes in colors of skin. scripts/emoji.mjs writes the list. */
export type Emoji = [emoji: string, name: string, words: string, skin?: number]
export interface Group { name: string; list: Emoji[] }

/** One press away. */
export const quick = ['👍', '❤️', '😂', '👀', '🎉']

/** With a color of skin, from 1 to 5. */
export const toned = (emoji: string, tone: number) => tone ? emoji.replace(/(\p{Emoji_Modifier_Base})\ufe0f?/gu, '$1' + String.fromCodePoint(0x1f3fa + tone)) : emoji
const bare = (emoji: string) => emoji.replace(/[\ufe0f\u{1f3fb}-\u{1f3ff}]/gu, '')

const wordsOf = (s: string) => s.toLowerCase().split(/[^\p{L}\p{N}+]+/u).filter(Boolean)
/** Every word typed begins a word of it. Its name counts for more than the other words for it. An emoji finds itself. */
export function find(groups: Group[], typed: string): Emoji[] {
  const wanted = wordsOf(typed), itself = bare(typed.trim()), out: { at: number; e: Emoji }[] = []
  for (const { list } of groups) for (const e of list) {
    if (itself && bare(e[0]) === itself) return [e]
    if (!wanted.length) continue
    const name = wordsOf(e[1]), more = wordsOf(e[2]), begins = (of: string[], w: string) => of.some(o => o.startsWith(w))
    if (!wanted.every(w => begins(name, w) || begins(more, w))) continue
    out.push({ e, at: e[1].toLowerCase() === typed.trim().toLowerCase() ? 0 : name[0]!.startsWith(wanted[0]!) ? 1 : wanted.every(w => begins(name, w)) ? 2 : wanted.every(w => more.includes(w)) ? 3 : 4 })
  }
  return out.sort((a, b) => a.at - b.at).map(o => o.e)
}
