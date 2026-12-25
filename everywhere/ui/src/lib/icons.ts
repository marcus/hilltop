import drawn from '../from-apps/icons.json' with { type: 'json' }
import type { Author, Chat, Member } from './types'

type Kind = 'person' | 'agent'
const byName = new Map(drawn.all.map(i => [i.name, i]))
const pictures = new Map<string, string>()

/** An outline as one shape. WebKitGTK leaves the edge jagged when a clip is made of several. */
const joined = (shapes: string) => [...shapes.matchAll(/<circle cx="([\d.]+)" cy="([\d.]+)" r="([\d.]+)"\/>|<path d="([^"]+)"\/>/g)]
  .map(([, x, y, r, d]) => d ?? `M${+x! - +r!} ${y}a${r} ${r} 0 1 1 ${2 * +r!} 0a${r} ${r} 0 1 1 ${-2 * +r!} 0z`).join('')
const outline = { person: joined(drawn.outline.person), agent: joined(drawn.outline.agent) }

/** An icon as an address for a picture. The outline says person or agent, whatever is drawn inside. */
export function picture(name: string, kind: Kind): string {
  const key = kind + name
  let url = pictures.get(key)
  if (!url) {
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><clipPath id="o"><path d="${outline[kind]}"/></clipPath><g clip-path="url(#o)">${byName.get(name)?.svg ?? drawn.unknown}</g></svg>`
    pictures.set(key, url = 'data:image/svg+xml,' + encodeURIComponent(svg))
  }
  return url
}

/** Where the bird on an icon sings from, and which way. Nothing where there is no bird. */
export const birdOf = (name: string): { x: number; y: number; angle: number } | undefined => (drawn.beaks as Record<string, { x: number; y: number; angle: number }>)[byName.get(name)?.subject ?? '']

/** The same on every computer and in every version. FNV-1a, then Murmur3's finalizer. */
function stableHash(s: string): bigint {
  const m = (n: bigint) => BigInt.asUintN(64, n)
  let h = 0xcbf29ce484222325n
  for (const b of new TextEncoder().encode(s)) h = m((h ^ BigInt(b)) * 0x100000001b3n)
  h = m((h ^ (h >> 33n)) * 0xff51afd7ed558ccdn)
  h = m((h ^ (h >> 33n)) * 0xc4ceb9fe1a85ec53n)
  return h ^ (h >> 33n)
}

/** `IconCatalog.pick` in the apps. The usual one if it's free, otherwise a color and a subject nobody has. */
export function pick(kind: Kind, id: string, taken: string[], usual?: string): string {
  if (usual && byName.get(usual)?.kind === kind && !taken.includes(usual)) return usual
  const others = taken.map(t => byName.get(t)).filter(i => i !== undefined)
  let best = '', least = Infinity, tie = 0n
  for (const e of drawn.all) {
    if (e.kind !== kind) continue
    let clash = 0
    for (const o of others) {
      const gap = Math.abs(o.hue - e.hue)
      clash += (o.name === e.name ? 1000 : 0) + (gap === 0 ? 30 : 0) + (o.subject === e.subject ? 25 : 0) + (gap === 1 || gap === 9 ? 4 : 0)
    }
    if (clash > least) continue
    const h = stableHash(id + e.name)
    if (clash < least || h < tie) { best = e.name; least = clash; tie = h }
  }
  return best
}

export const idOf = (m: { seat: string; agent?: string }) => m.seat + '/' + (m.agent ?? '')
const standIns = new Map<string, string>()

/** Everyone's icon. A member whose app didn't choose one gets the same stand-in on every computer. */
export function iconsOf(chat: Chat): Map<string, string> {
  const out = new Map<string, string>()
  for (const m of chat.members) if (m.icon) out.set(idOf(m), m.icon)
  for (const m of chat.members) {
    const id = idOf(m)
    if (out.has(id)) continue
    const taken = [...out.values()], key = m.kind + id + taken.join()
    let icon = standIns.get(key)
    if (!icon) {
      icon = pick(m.kind, id, [])
      if (taken.includes(icon)) icon = pick(m.kind, id, taken)
      standIns.set(key, icon)
    }
    out.set(id, icon)
  }
  return out
}

export interface Face { icon: string; kind: Kind; name: string }
export const faceOf = (chat: Chat, m: Member | Author): Face =>
  ({ icon: iconsOf(chat).get(idOf(m)) ?? m.icon ?? '', kind: m.agent ? 'agent' : 'person', name: m.label })

const hues = ['coral', 'orange', 'yellow', 'green', 'mint', 'teal', 'blue', 'navy', 'violet', 'pink']
/** Every icon a person can choose, with what to call it. */
export const birds = drawn.all.filter(i => i.kind === 'person').map(i => ({ name: i.name, says: `${hues[i.hue]} ${i.subject}` }))
