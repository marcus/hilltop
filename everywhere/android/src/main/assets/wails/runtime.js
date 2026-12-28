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

// Cover the interval before a local send appears in the outbox, and
// the download before Android can start saving or sharing a file.
let transfers = 0
function transfer(work) {
  if (++transfers === 1) send('', 'Transferring', [true])
  return work.finally(() => { if (--transfers === 0) send('', 'Transferring', [false]) })
}

export const Call = {
  ByName(name, ...args) {
    const method = name.slice('main.Hilltop.'.length)
    if (['OpenFile', 'ShareFile', 'CopyFile', 'SaveFile', 'CopyMarked'].includes(method)) {
      const file = method === 'CopyMarked' ? invoke(method, args) : invoke('Export', args.slice(0, 3))
      return transfer(file.then(path => typeof path === 'string' ? invoke('HandOut', [method, path]) : path))
    }
    const call = invoke(method, args)
    return method === 'Run' && args[0][0] === 'send' ? transfer(call) : call
  }
}

function invoke(method, args) {
  const id = crypto.randomUUID()
  const result = new Promise(resolve => pending.set(id, resolve))
  send(id, method, args)
  result.cancel = () => { if (pending.delete(id)) send(id, 'Cancel', []) }
  return result
}

export const Events = {
  On(name, f) {
    if (!listeners.has(name)) listeners.set(name, new Set())
    listeners.get(name).add(f)
    if (name === 'link') send('', 'Ready', [])
    return () => listeners.get(name).delete(f)
  }
}
