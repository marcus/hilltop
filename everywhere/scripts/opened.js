// Says what is on screen, once something is.
(async () => {
  for (let i = 0; i < 100 && !document.querySelector('h1'); i++) await new Promise(done => setTimeout(done, 200))
  const { Events } = await import('/wails/runtime.js')
  Events.Emit('measured', 'on screen: ' + ((document.querySelector('h1 .line') ?? document.querySelector('h1'))?.textContent ?? 'nothing'))
})()
