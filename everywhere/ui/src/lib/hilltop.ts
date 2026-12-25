import { clean } from './markdown'
import type { Heard, Kept, Look } from './types'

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

const ask = <T>(name: string, ...args: unknown[]) => runtime.Call.ByName('main.Hilltop.' + name, ...args) as Promise<T>

/** Every string in it, safe to show. */
function cleaned<T>(value: T): T {
  if (typeof value === 'string') return clean(value) as T
  if (value && typeof value === 'object') for (const k in value) value[k] = cleaned(value[k])
  return value
}

/** Runs the command and gives what it prints, or throws what it says went wrong. */
export const run = <T>(args: string[], input = '') => answer<T>(ask('Run', args, input))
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

export const begin = () => ask<{ look: Look; kept: Partial<Kept> | null; link: string; front: boolean; version: string }>('Begin')
/** This computer, as your other devices will list it. */
export const device = () => ask<{ name: string; kind: string }>('Device')
export const keep = (kept: Kept) => ask<void>('Keep', JSON.stringify(kept))
export const quit = () => ask<void>('Quit')
export const openLink = (address: string) => ask<void>('Open', address)
export const copy = (text: string) => ask<boolean>('Copy', text)
/** The words on the clipboard, for Paste in a menu. A page can't look by itself. */
export const pasted = () => ask<string>('Pasted')
/** `thread` is empty for the chat itself, and `sound` for none. */
export const notify = (chat: string, thread: string, title: string, text: string, sound: string) => ask<void>('Notify', chat, thread, title, text, sound)
export const play = (sound: string) => ask<void>('Play', sound)
/** Nothing where Hilltop can't open at login. */
export const atLogin = () => ask<boolean | null>('AtLogin')
export const openAtLogin = (on: boolean) => ask<void>('OpenAtLogin', on)
export const withdraw = (chat: string) => ask<void>('Withdraw', chat)

export const onHeard = (f: (e: Heard) => void) => runtime.Events.On('heard', e => f(cleaned(JSON.parse(e.data as string))))
export const onLook = (f: (l: Look) => void) => runtime.Events.On('look', e => f(e.data as Look))
export const onFront = (f: (front: boolean) => void) => runtime.Events.On('front', e => f(e.data as boolean))
export const onLink = (f: (link: string) => void) => runtime.Events.On('link', e => f(e.data as string))
/** A notification was pressed. */
export const onOpen = (f: (to: { chat: string; thread?: string }) => void) => runtime.Events.On('open', e => f(e.data as { chat: string; thread?: string }))
