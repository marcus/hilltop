// Plays the example chat once it is in view. Without scripts or with less motion, all of it is simply there.
const demo = document.querySelector('.demo'), log = demo.querySelector('.log'), said = log.querySelector('.said'), box = demo.querySelector('.typed-in')
const again = demo.querySelector('.again'), label = again.querySelector('span'), sound = demo.querySelector('.sound')
const less = matchMedia('(prefers-reduced-motion: reduce)'), parts = [...demo.querySelectorAll('[data-step]')], part = name => parts.find(it => it.dataset.step === name)

/** Whatever changes in the chat, what was there moves up at the same speed. */
function change(how) {
  const before = log.scrollTop
  how()
  log.scrollTop = log.scrollHeight
  const up = log.scrollTop - before
  demo.style.setProperty('--under', log.scrollTop ? 1 : 0)
  if (up > 0) said.animate([{ transform: `translateY(${up}px)` }, { transform: 'none' }], { duration: 240, easing: 'ease-out' })
}
const comes = name => () => change(() => { part(name).classList.remove('later'); part(name).classList.add('comes') })
/** The three dots stand where the words will be. */
const starts = name => () => change(() => {
  const body = part(name).lastElementChild, dots = document.createElement('div')
  dots.className = 'dots'; dots.setAttribute('aria-hidden', 'true'); dots.append(...[1, 2, 3].map(() => document.createElement('i')))
  body.classList.add('waits'); body.insertBefore(dots, body.querySelector('.words')); comes(name)()
})
const says = name => () => change(() => {
  const body = part(name).lastElementChild, words = body.querySelector('.words')
  body.querySelector('.dots')?.remove(); body.classList.remove('waits'); words.classList.add('comes')
})
const sends = name => () => { box.textContent = ''; comes(name)() }

// What happens, and how many milliseconds after the one before.
const script = []
let end = 0
const then = (after, what) => script.push({ at: end += after, what })
const types = (after, words) => { end += after; for (let i = 1; i <= words.length; i++) then(32, () => { box.textContent = words.slice(0, i) }) }
types(500, 'The kart slides wide on the last corner. @Finch, can you find out why?')
then(450, sends('robin'))
then(900, starts('finch'))
then(1900, says('finch'))
then(3600, comes('party'))
then(900, comes('sam'))
then(900, () => sound.classList.remove('read'))
then(1200, starts('wren'))
then(1900, says('wren'))
then(2600, () => { part('chosen').classList.remove('later'); comes('picks-robin')() })
then(900, comes('picks-sam'))
then(1100, starts('build'))
then(1500, says('build'))
types(1300, 'Held the corner on the first try!')
then(400, sends('end'))

let time = 0, next = 0, last, playing = false, inView = false, turning = false
const show = () => { const on = playing; again.classList.toggle('done', !on); label.textContent = on ? 'Pause' : next === script.length ? 'Play Again' : 'Play' }
function reset() {
  time = next = 0; box.textContent = ''; log.scrollTop = 0; demo.style.setProperty('--under', 0); sound.classList.add('read')
  for (const it of parts) { it.classList.add('later'); it.classList.remove('comes') }
  for (const it of demo.querySelectorAll('.waits')) it.classList.remove('waits')
  for (const it of demo.querySelectorAll('.dots')) it.remove()
  for (const it of demo.querySelectorAll('.words')) it.classList.remove('comes')
}
function turn(now) {
  if (!playing || !inView) { turning = false; return }
  // A tab nobody looked at goes on where it was.
  time += Math.min(100, now - (last ?? now)); last = now
  while (next < script.length && script[next].at <= time) script[next++].what()
  if (next === script.length) { playing = turning = false; show(); return }
  requestAnimationFrame(turn)
}
const go = () => { if (playing && inView && !turning) { turning = true; last = undefined; requestAnimationFrame(turn) } }

again.addEventListener('click', () => {
  if (next === script.length) reset()
  playing = !playing; show(); go()
})
const seen = new IntersectionObserver(([it]) => { inView = it.isIntersecting; go() }, { threshold: .4 })
/** With less motion there is nothing to play, and the whole chat is there. */
function set() {
  const plays = !less.matches
  demo.classList.toggle('plays', plays); again.hidden = !plays; seen.disconnect()
  reset()
  if (plays) { playing = true; show(); seen.observe(log) } else { playing = false; sound.classList.remove('read'); for (const it of parts) it.classList.remove('later') }
}
less.addEventListener('change', set)
set()
