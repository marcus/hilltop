// How long it takes from the key to another chat being drawn. Reports to the
// app it runs in, or gives its result to whoever started it.
(async () => {
  const drawn = () => new Promise(done => requestAnimationFrame(() => { const c = new MessageChannel(); c.port1.onmessage = done; c.port2.postMessage(0) }))
  const press = (key, more) => dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...more }))
  const title = () => document.querySelector('section h1 .title-text')?.textContent
  const wait = ms => new Promise(done => setTimeout(done, ms))
  const work = [], until = [], to = {}, still = []
  // What the screen alone takes when nothing changes.
  for (let i = 0; i < 20; i++) { await wait(40 + Math.random() * 17); const start = performance.now(); await drawn(); still.push(performance.now() - start) }
  const count = document.querySelectorAll('nav .row:not(.rest), nav .ghead[data-chat]').length
  for (let i = 0; i < 12; i++) press('ArrowUp', { altKey: true })
  await wait(300)
  for (let i = 0; i < 60; i++) {
    const down = Math.floor(i / (count - 1)) % 2 === 0, from = title()
    // Not in step with the screen, as nobody's fingers are.
    await wait(40 + Math.random() * 17)
    const start = performance.now()
    press(down ? 'ArrowDown' : 'ArrowUp', { altKey: true })
    await Promise.resolve()
    document.body.offsetHeight
    work.push(performance.now() - start)
    await drawn()
    const all = performance.now() - start
    until.push(all)
    if (title() === from) throw new Error('It stayed on ' + from)
    ;(to[title()] ??= []).push(all)
  }
  const of = (list, p) => +[...list].sort((a, b) => a - b)[Math.min(list.length - 1, Math.floor(list.length * p))].toFixed(1)
  const sum = l => `middle ${of(l, 0.5)} ms, 95% ${of(l, 0.95)} ms, worst ${of(l, 1)} ms`
  const said = [`nothing: ${sum(still)}`, `work: ${sum(work)}`, `key to drawn: ${sum(until)}`, ...Object.entries(to).map(([t, l]) => `  ${t}: middle ${of(l, 0.5)} ms, worst ${of(l, 1)} ms`)].join('\n')
  const app = await import('/wails/runtime.js').catch(() => {})
  app?.Events?.Emit('measured', said)
  return said
})().catch(async e => { (await import('/wails/runtime.js')).Events.Emit('measured', 'failed: ' + e.message); return 'failed: ' + e.message })
