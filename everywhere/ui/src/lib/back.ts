import { onBack, phone } from './phone.ts'

// What Back goes back from, the last one first. A chat lies on the list and a thread on its chat, whichever was drawn first. Everything else lies on those.
const open: { close: () => void; on: number }[] = []

/** Says that something is open, and how Back closes it. Gives what to call when it's gone. */
export function closes(close: () => void, on = 3): () => void {
  if (!phone) return () => {}
  const it = { close, on }, after = open.findIndex(o => o.on > on)
  open.splice(after < 0 ? open.length : after, 0, it)
  return () => { const i = open.indexOf(it); if (i >= 0) open.splice(i, 1) }
}
onBack(() => { const last = open.at(-1); last?.close(); return !!last })
