// Android supplies the two operations used by hilltop.ts at the same URL
// the desktop shell serves. Each document has its own set of call IDs.
const pending = new Map()
const listeners = new Map()
const send = (id, method, args) => HilltopPhone.postMessage(JSON.stringify({ id, method, args }))

HilltopPhone.onmessage = message => {
  const { id, event, data } = JSON.parse(message.data)
  if (event) {
    listeners.get(event)?.forEach(f => f({ data }))
  } else {
    pending.get(id)?.(data)
    pending.delete(id)
  }
}

export const Call = {
  ByName(name, ...args) {
    const id = crypto.randomUUID()
    const result = new Promise(resolve => pending.set(id, resolve))
    send(id, name.slice('main.Hilltop.'.length), args)
    result.cancel = () => { if (pending.delete(id)) send(id, 'Cancel', []) }
    return result
  }
}
export const Events = {
  On(name, f) {
    if (!listeners.has(name)) listeners.set(name, new Set())
    listeners.get(name).add(f)
    if (name === 'link') send('', 'Ready', [])
    return () => listeners.get(name).delete(f)
  }
}
