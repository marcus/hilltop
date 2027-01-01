import { placeOf } from './chats.ts'
import type { Attachment, Message, WaitingFile } from './types'

// What a file is, and where pictures go. The same as Attachment.swift and Mosaic.swift.

export const isPicture = (f: Attachment) => f.picture === true && !!f.width && !!f.height
/** Larger pictures wait until someone asks for them. */
export const waitsToBeAsked = (f: Attachment) => f.size > 20_000_000 && !f.path
export const picturesIn = (m: Message) => (m.files ?? []).filter(isPicture)

/** The way the Finder writes it. */
export function sizeText(n: number): string {
  const cut = (x: number, digits: number) => String(Number(x.toFixed(digits)))
  return n === 0 ? 'Zero KB' : n === 1 ? '1 byte' : n < 1000 ? `${n} bytes` : n < 999.5e3 ? `${Math.round(n / 1e3)} KB` : n < 999.95e6 ? `${cut(n / 1e6, 1)} MB` : `${cut(n / 1e9, 2)} GB`
}

/** Its size, and where it comes from when that isn't the server. */
export function aboutOf(f: Attachment, m: Message): string {
  const size = sizeText(f.size)
  if (!f.straight || m.local || (f.path && !m.from?.mine)) return size
  return f.path ? `${size}, goes while Hilltop is open` : `${size}, straight from ${m.from?.mine ? 'where you sent it' : m.from?.name ?? 'them'}`
}

const kinds: [string[], string][] = [
  [['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'tif', 'tiff', 'psd', 'svg', 'bmp'], 'photo'],
  [['zip', 'gz', 'tgz', '7z', 'rar', 'xz', 'dmg', 'pkg'], 'zip'],
  [['blend', 'stl', 'obj', 'fbx', 'glb', 'gltf', 'usdz', 'step', '3mf', 'ply'], 'cube'],
  [['swift', 'go', 'py', 'js', 'ts', 'c', 'h', 'cpp', 'rs', 'rb', 'lua', 'gd', 'sh', 'json', 'html', 'css'], 'code'],
  [['csv', 'xlsx', 'numbers'], 'table'],
  [['pdf', 'txt', 'md', 'rtf', 'doc', 'docx', 'pages'], 'text'],
]
export type Symbol = 'photo' | 'film' | 'wave' | 'zip' | 'cube' | 'code' | 'table' | 'text' | 'file'
/** A drawing for its row, by what it is. */
export function symbolOf(f: Attachment): Symbol {
  const dot = f.name.lastIndexOf('.'), ending = dot > 0 ? f.name.slice(dot + 1).toLowerCase() : '', kind = kinds.find(k => k[0].includes(ending))?.[1] as Symbol | undefined
  if (isPicture(f) || kind === 'photo') return 'photo'
  const type = f.type?.split('/')[0]
  return f.video || type === 'video' ? 'film' : type === 'audio' ? 'wave' : kind ?? 'file'
}

/** The same words the command uses, for a message it hasn't seen yet. */
export function summaryOf(files: Attachment[]): string | undefined {
  const pictures = files.filter(isPicture).length
  if (files.length < 2) return pictures ? 'Picture' : files[0]?.name
  return pictures === files.length ? `${pictures} pictures` : `${files.length} files`
}
export const attachmentOf = (f: WaitingFile): Attachment => ({ id: f.id, name: f.name, size: f.size, frame: f.frame, picture: !!f.width, width: f.width, height: f.height })

export function frameTime(ms: number): string {
  return `${Math.floor(ms / 60000)}:${String(Math.floor(ms / 1000) % 60).padStart(2, '0')}.${String(ms % 1000).padStart(3, '0')}`
}
export function sending(files: WaitingFile[]) {
  return { files: files.map(f => f.path), frames: files.some(f => f.frame) ? files.map(f => f.frame ?? null) : undefined }
}

/** A picture in the chat, in a thread or in the list of what was shared. */
export interface Viewing { chat: string; message: string; file: string; thread?: string
  /** Which choice of a question it belongs to, from 0. Then only the choices are beside it. */
  choice?: number
  /** And which question, when the card has several. */
  part?: number
  from?: DOMRect; within?: DOMRect }
/** Every picture in the chat, or in the thread one was opened in, in order. */
export function galleryOf(messages: Map<string, Message[]>, v: { chat: string; thread?: string; message?: string; choice?: number; part?: number }): { message: Message; file: Attachment; choice?: number }[] {
  const all = messages.get(placeOf(v.chat, v.thread)) ?? []
  if (v.choice !== undefined) {
    const message = all.find(m => m.id === v.message), pictures = message ? picturesIn(message).filter(f => !f.gone) : []
    return ((v.part === undefined ? message?.question : message?.question?.questions?.[v.part])?.choices ?? []).flatMap((o, choice) => { const file = pictures.find(f => f.id === o.file); return file ? [{ message: message!, file, choice }] : [] })
  }
  return all.filter(m => !m.local).flatMap(message => picturesIn(message).filter(f => !f.gone).map(file => ({ message, file })))
}

// MARK: Pictures that come together

/** Beyond this, a picture on its own is cropped, and the whole of it is a click away. */
export const stretch = 3
export const gap = 4, widest = 480, tallestRow = 220
const largest = { width: 400, height: 320 }

/** Two or three to a row, the larger ones first, and never one left over on its own. */
export function rowsOf<T>(all: T[]): T[][] {
  if (all.length <= 3) return [all]
  const out: T[][] = []
  for (let at = 0; at < all.length;) { const n = (all.length - at) % 3 === 0 ? 3 : 2; out.push(all.slice(at, at + n)); at += n }
  return out
}
export const ratioOf = (f: { width?: number; height?: number }) => Math.min(Math.max((f.width ?? 1) / Math.max(f.height ?? 1, 1), 0.6), 2)
/** One picture on its own. Never larger than the picture itself, and in a narrow place it keeps its shape. */
export function single(f: { width?: number; height?: number }): { width: number; height: number } {
  const w = Math.max(f.width ?? 1, 1), h = Math.max(f.height ?? 1, 1), cw = Math.min(w, h * stretch), ch = Math.min(h, w * stretch)
  const scale = Math.min(1, largest.width / cw, largest.height / ch)
  return { width: Math.max(Math.round(cw * scale), 1), height: Math.max(Math.round(ch * scale), 1) }
}
