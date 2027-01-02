import { android } from './phone'
import type { Piece } from './ink'
import { clean } from './markdown'
import type { Heard, Kept, LinkPreview, Look, Progress, WaitingFile } from './types'

// The doorway to the program around the screens. Everything here has the same
// name in hilltop.go. Another shell would replace this file and nothing else.

interface Runtime {
  Call: { ByName(name: string, ...args: unknown[]): Promise<unknown> & { cancel(): void } }
  Events: { On(name: string, heard: (event: { data: unknown }) => void): () => void }
}
// @ts-expect-error The app serves it.
import * as served from '/wails/runtime.js'
const runtime = served as Runtime

export class Problem extends Error {
  code: string
  constructor(code: string, message: string) { super(message); this.code = code }
}
export const problemOf = (e: unknown) => e instanceof Problem ? e : new Problem('unknown', 'Hilltop couldn’t finish that. Try again.')

let active = 0
export const busy = () => active > 0
async function ask<T>(name: string, ...args: unknown[]): Promise<T> {
  active++
  try { return await runtime.Call.ByName('main.Hilltop.' + name, ...args) as T }
  finally { active-- }
}

/** Every string in it, safe to show. */
function cleaned<T>(value: T): T {
  if (typeof value === 'string') return clean(value) as T
  if (value && typeof value === 'object') for (const k in value) value[k] = cleaned(value[k])
  return value
}

// Sample data is only loaded in development when ?sample= is in the URL, so production builds never include it.
let sampleMod: Promise<typeof import('./sample')> | undefined
const isSample = () => import.meta.env.DEV && typeof location !== 'undefined' && new URLSearchParams(location.search).has('sample')
async function runInSample<T>(args: string[], input: string): Promise<T> {
  const { runSample } = await (sampleMod ??= import('./sample'))
  try { return cleaned(runSample(args, input) as T) }
  catch (e) { if (e instanceof Error && 'code' in e) throw new Problem(String(e.code), e.message); throw e }
}

/** Runs the command and gives what it prints, or throws what it says went wrong. */
export const run = <T>(args: string[], input = '') =>
  import.meta.env.DEV && isSample() ? runInSample<T>(args, input) : answer<T>(ask('Run', args, input))
/** Runs one that waits for another device. Stopping it ends the command too, and the answer never comes. */
export function wait<T>(args: string[], input: string) {
  const call = runtime.Call.ByName('main.Hilltop.Wait', args, input)
  return { answer: answer<T>(call), stop: () => call.cancel() }
}
async function answer<T>(call: Promise<unknown>): Promise<T> {
  const out = await call as T & { error?: { code: string; message: string } }
  if (out && !Array.isArray(out) && out.error) throw new Problem(out.error.code, out.error.message)
  return cleaned(out)
}

export const begin = () => ask<{ look: Look; kept: Partial<Kept> | null; link: string; front: boolean; version: string; update: Update }>('Begin')
/** How far along a newer Hilltop is, where Hilltop gets it itself. */
export interface Update { state: 'off' | 'idle' | 'checking' | 'downloading' | 'ready' | 'current' | 'failed'; version?: string }
export const onUpdate = (f: (u: Update) => void) => runtime.Events.On('update', e => f(e.data as Update))
export const onTrayUpdate = (f: (since: number) => void) => runtime.Events.On('trayUpdate', e => f(e.data as number))
export const updateInTray = (since: number) => ask<void>('UpdateInTray', since)
export const checkForUpdate = () => ask<void>('CheckForUpdate')
export const restartToUpdate = () => ask<void>('RestartToUpdate')
/** This computer, as your other devices will list it. */
export const device = () => ask<{ name: string; kind: string }>('Device')
export const keep = (kept: Kept) => ask<void>('Keep', JSON.stringify(kept))
/** Only the window. Hilltop goes on listening. */
export const closeWindow = () => ask<void>('Close')
export const quit = () => ask<void>('Quit')
export const openLink = (address: string) => ask<void>('Open', address)
export const copy = (text: string) => ask<boolean>('Copy', text)
/** The words on the clipboard, for Paste in a menu. A page can't look by itself. */
export const pasted = () => ask<string>('Pasted')
/** `thread` is empty for the chat itself, and `sound` for none. */
export const notify = (chat: string, thread: string, title: string, text: string, sound: string, seen = '', wake?: unknown) => ask<void>('Notify', chat, thread, title, text, sound, ...(android ? wake ? [wake] : [] : [seen]))
export const play = (sound: string) => ask<void>('Play', sound)
/** Nothing where Hilltop can't open at login. */
export const atLogin = () => ask<boolean | null>('AtLogin')
export const openAtLogin = (on: boolean) => ask<void>('OpenAtLogin', on)
export const withdraw = (chat: string, deleted?: string) => ask<void>('Withdraw', chat, ...(deleted ? [deleted] : []))
export const notificationSettings = () => ask<void>('NotificationSettings')
export const noticeChats = (shared: string[], unread: Record<string, number>, sending: boolean) => ask<void>('Chats', shared, unread, sending)

export const onHeard = (f: (e: Heard) => void) => runtime.Events.On('heard', e => f(cleaned(JSON.parse(e.data as string))))
export const onLook = (f: (l: Look) => void) => runtime.Events.On('look', e => f(e.data as Look))
/** Files that other programs opened with Hilltop. `given` says there are some, and they are handed over once. */
export const givenText = () => ask<string>('GivenText')
export const given = () => ask<string[] | null>('Given')
export const onGiven = (f: () => void) => runtime.Events.On('given', f)
export const onFront = (f: (front: boolean) => void) => runtime.Events.On('front', e => f(e.data as boolean))
export const onLink = (f: (link: string) => void) => runtime.Events.On('link', e => f(e.data as string))
/** Notifications someone pressed, or wrote an answer in. `onPressed` says there are some, and they are handed over once. */
export interface Pressed { chat: string; thread?: string; seen?: string; text?: string }
export const pressed = () => ask<Pressed[] | null>('Pressed')
export const onPressed = (f: () => void) => runtime.Events.On('pressed', f)

// Files. Hilltop reads and writes them, and the page only draws what it is given to draw.
type Failing<T> = T & { error?: { code: string; message: string } }
async function attempt<T>(name: string, ...args: unknown[]): Promise<T> {
  const out = await ask<Failing<T>>(name, ...args)
  if (out.error) throw new Problem(out.error.code, clean(out.error.message))
  return out
}
export interface Seen { url: string; width: number; height: number }
export interface Over { in: boolean; x: number; y: number; paths?: string[] }
export const choose = (source?: string) => ask<string[] | null>('Choose', ...(android ? [source ?? 'Files'] : []))
/** One picture for an icon. */
export const choosePicture = async (camera = false) => (await (android ? ask<string[] | null>('Choose', camera ? 'Camera' : 'Photo') : ask<string[] | null>('ChoosePicture')))?.[0]
/** The square of a waiting picture that starts at x and y, as a file. All three are parts of its width. */
export const cutPicture = async (id: string, x: number, y: number, side: number) => (await attempt<{ path: string }>('CutPicture', id, x, y, side)).path
/** The files on the clipboard, or if `pictures` a picture that is there without one. */
export const pastedFiles = (pictures: boolean) => ask<string[] | null>('PastedFiles', pictures)
export const takeIn = (id: string, path: string) => attempt<WaitingFile>('TakeIn', id, path)
export const letGo = (ids: string[]) => ask<void>('LetGo', ids)
export const stillWaiting = (files: WaitingFile[]) => ask<WaitingFile[]>('StillWaiting', files)
/** A copy of a picture somebody sent, to draw on. */
export const takeSent = (id: string, chat: string, message: string, file: string) => attempt<WaitingFile>('TakeSent', id, chat, message, file)
/** A waiting picture as it came, and the marks that are on it. */
export const markUp = (file: WaitingFile) => attempt<Seen & { marks?: string }>('MarkUp', file)
export const closeMarkUp = (id: string) => ask<void>('CloseMarkUp', id)
export const marksOf = (file: WaitingFile) => attempt<{ marks: string }>('MarksOf', file)
export const keepMarks = (file: WaitingFile, marks: string) => attempt<object>('KeepMarks', file, marks)
/** Makes the file that goes. The pieces are the marks. What is hidden or cut away is taken out there. */
export const drawMarks = (file: WaitingFile, pieces: Piece[]) => attempt<WaitingFile>('DrawMarks', file, pieces)
export const removeMarks = (file: WaitingFile) => attempt<WaitingFile>('RemoveMarks', file)
export const copyMarked = (file: WaitingFile, marks: string, pieces: Piece[]) => attempt<object>('CopyMarked', file, marks, pieces)
export const movie = (chat: string, message: string, file: string) => attempt<{ url: string }>('Movie', chat, message, file)
export const closeMovie = (url: string) => ask<void>('CloseMovie', url)
export const takeFrame = (id: string, png: string) => attempt<WaitingFile>('TakeFrame', id, png)
export const pictureOf = async (chat: string, message: string, file: string, large: boolean): Promise<Seen> => import.meta.env.DEV && isSample() ? (await import('./sample')).samplePicture(file) : attempt<Seen>('Picture', chat, message, file, large)
/** What would go with a message that says this. */
export const previewOf = (text: string, typing: boolean) => answer<{ preview: LinkPreview | null }>(ask('Preview', text, typing))
/** The page on this computer that holds a site's player. */
export const playerAt = (address: string) => ask<string>('Player', address)
export const openFile = (chat: string, message: string, file: string) => attempt<object>('OpenFile', chat, message, file)
export const shareFile = (chat: string, message: string, file: string) => attempt<object>('ShareFile', chat, message, file)
export const saveFile = (chat: string, message: string, file: string) => attempt<object>('SaveFile', chat, message, file)
export const copyFile = (chat: string, message: string, file: string, isPicture: boolean) => attempt<object>('CopyFile', chat, message, file, isPicture)
/** For signing out: every copy that isn't in Downloads. */
export const forgetFiles = () => ask<void>('ForgetFiles')
export const drag = (chat: string, message: string, file: string, name: string, isPicture: boolean) => ask<void>('Drag', chat, message, file, name, isPicture)
export const onComing = (f: (p: Progress) => void) => runtime.Events.On('coming', e => f(e.data as Progress))
export const onOver = (f: (o: Over) => void) => {
  runtime.Events.On('over', e => f(e.data as Over))
  // On Windows files are dragged over the page itself. On Linux the window hears of them first.
  const files = (e: DragEvent) => e.dataTransfer?.types.includes('Files')
  addEventListener('dragover', e => { if (files(e)) f({ in: true, x: e.clientX, y: e.clientY }) })
  addEventListener('dragleave', e => { if (!e.relatedTarget) f({ in: false, x: 0, y: 0 }) })
  addEventListener('drop', () => f({ in: false, x: 0, y: 0 }))
}
export const onDropped = (f: (o: Over) => void) => runtime.Events.On('dropped', e => f(e.data as Over))
