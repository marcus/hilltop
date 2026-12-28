// Accounts and devices, in the words of Account.swift and ChatStore+Devices.swift. What the command prints has its names.

export interface Account {
  signed_in: boolean; username?: string; device_id?: string; device_name?: string; device_kind?: string
  /** People who know the username can invite you with it. */
  open_to_invitations?: boolean
  /** This account is from before that, and you haven't said yet. */
  ask_invitations?: boolean
}
export interface Device { id: string; name?: string; kind?: string; last_seen_at: number; current?: boolean }
export interface Pairing { id: string; url: string; expires_at: number }
export interface Asking { id: string; state: string; device_name?: string; device_kind?: string }
export interface Email { email?: string; enabled: boolean }

export function kindLabel(kind = ''): string {
  switch (kind.toLowerCase()) {
    case 'mac': case 'darwin': case 'macos': return 'Mac'
    case 'iphone': case 'ios': return 'iPhone'
    case 'ipad': return 'iPad'
    case 'android': return 'Android'
    case 'linux': return 'Linux'
    case 'windows': return 'Windows'
    default: return 'Device'
  }
}
export function symbolOf(kind = ''): 'laptop' | 'phone' | 'tablet' | 'desktop' {
  const label = kindLabel(kind)
  return label === 'Mac' ? 'laptop' : label === 'iPhone' || label === 'Android' ? 'phone' : label === 'iPad' ? 'tablet' : 'desktop'
}
export const nameOf = (d: { name?: string; kind?: string }) => d.name?.trim() || kindLabel(d.kind)

const ago = new Intl.RelativeTimeFormat('en', { numeric: 'always' })
const units = [['year', 31_536_000], ['month', 2_592_000], ['week', 604_800], ['day', 86_400], ['hour', 3600], ['minute', 60]] as const
export function lastActive(d: Device, now: number): string {
  if (!(d.last_seen_at > 0)) return 'Recently active'
  const seconds = (now - d.last_seen_at) / 1000
  if (seconds < 90) return 'Active just now'
  const [unit, long] = units.find(([, long]) => seconds >= long)!
  return 'Active ' + ago.format(-Math.floor(seconds / long), unit)
}
/** This one first, then the one used last. */
export const inOrder = (list: Device[]) => [...list].sort((a, b) => Number(!!b.current) - Number(!!a.current) || b.last_seen_at - a.last_seen_at || (a.id < b.id ? -1 : 1))

export const signInTitle = (chats: number) => chats < 1 ? 'Sign In' : chats === 1 ? 'Sign In and Add 1 Chat' : `Sign In and Add ${chats} Chats`
export const whereTheCodeIs = 'The code is on your other device, in Settings\u00a0→ Devices\u00a0→ Add\u00a0a\u00a0Device.'
export const stillSignedIn = 'Still signed in on another device? Choose Settings\u00a0→ Devices\u00a0→ Add\u00a0a\u00a0Device there.'

/** A pairing link in what was pasted, also in the short form a camera reads. */
export function pairingIn(text: string): string | undefined {
  const s = text.trim().replaceAll('/pair%23', '/pair#').replace(/^hilltop:(?=https?:\/\/)/i, '').replace(/^hilltop:\/\//i, 'https://')
  return s.match(/https?:\/\/[^\s<>"#?]*\/pair#[A-Za-z0-9_-]+/)?.[0]
}
/** Its secret is 32 random bytes, which is 43 characters. */
export const isWholePairing = (text: string) => (pairingIn(text)?.split('#')[1]?.length ?? 0) >= 43
/** What the code holds. There is no web page behind a pairing link, so a camera goes straight to the app.
 * A local server has no https, which the short form stands for. */
export const codeOf = (url: string) => url.startsWith('https://') ? 'hilltop' + url.slice(5) : 'hilltop:' + url

/** Four groups of five letters and digits, none that look alike. */
export function strongPassword(): string {
  const letters = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789', fair = 256 - 256 % letters.length
  let out = ''
  while (out.length < 20) for (const b of crypto.getRandomValues(new Uint8Array(32))) if (b < fair && out.length < 20) out += letters[b % letters.length]
  return out.match(/.{5}/g)!.join('-')
}
