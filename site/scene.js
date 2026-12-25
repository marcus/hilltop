// The letter over the valley. It flies its dotted path when something goes out, and you can carry it to a door yourself.
const scene = document.querySelector('.scene'), svg = scene.querySelector('svg'), air = svg.querySelector('#air')
const letter = svg.querySelector('.letter'), trail = svg.querySelector('.reveal'), homes = [...svg.querySelectorAll('.home')]
const calm = matchMedia('(prefers-reduced-motion: reduce)')
const length = air.getTotalLength(), doors = [{ x: 272, y: 560 }, { x: 1267, y: 565 }]

// Where it is at each step of the way, and how it leans. The angle is carried through the loop, so it goes all the way round.
const steps = 400, way = []
for (let i = 0, turn = 0, was; i <= steps; i++) {
  const s = length * i / steps, p = air.getPointAtLength(s), a = air.getPointAtLength(Math.max(0, s - 5)), b = air.getPointAtLength(Math.min(length, s + 5))
  const angle = Math.atan2(b.y - a.y, b.x - a.x) * 180 / Math.PI
  if (was !== undefined) turn += ((angle - was + 540) % 360) - 180; else turn = angle
  was = angle; way.push({ x: p.x, y: p.y, turn })
}
const rest = way.reduce((best, p, i) => Math.abs(p.x - 779) < Math.abs(way[best].x - 779) ? i : best, 0) / steps
const lean = -13.2, round = way[Math.round(rest * steps)].turn
/** Far away it is small. */
const size = t => { const near = Math.min(1, Math.min(t, 1 - t) / .3); return .16 + .84 * near * near * (3 - 2 * near) }
const at = t => {
  const i = Math.min(steps - 1, Math.floor(t * steps)), f = t * steps - i, a = way[i], b = way[i + 1], mix = k => a[k] + (b[k] - a[k]) * f
  return { x: mix('x'), y: mix('y'), turn: mix('turn') - round + lean, size: size(t) }
}
const put = ({ x, y, turn, size }, shown = 1) => { letter.setAttribute('transform', `translate(${x} ${y}) rotate(${turn}) scale(${size})`); letter.setAttribute('opacity', shown) }

const frame = () => new Promise(requestAnimationFrame), wait = ms => new Promise(done => setTimeout(done, ms))
const ease = t => t < .5 ? 4 * t ** 3 : 1 - (2 - 2 * t) ** 3 / 2, settle = t => 1 - (1 - t) ** 3
/** Runs a movement of so many milliseconds, from 0 to 1. */
async function over(ms, draw) {
  const start = await frame()
  for (let now = start; now - start < ms; now = await frame()) draw((now - start) / ms)
  draw(1)
}
const fly = (from, to, ms, curve = ease, each) => over(ms, k => {
  const t = from + (to - from) * curve(k)
  put(at(t), Math.min(1, t / .02, (1 - t) / .02)); each?.(t)
})
/** Someone got a letter: their windows light up and the chimney says how they feel about it. */
async function welcome(side) {
  const home = homes[side]
  home.classList.remove('lit'); void home.getBoundingClientRect(); home.classList.add('lit')
  setTimeout(() => home.classList.remove('lit'), 2800)
  await wait(calm.matches ? 0 : 850)
}

let busy = false
/** Delivers the letter, and an answer comes back. Then a new one sets out. */
async function deliver(side = 1, carried) {
  if (busy) return
  busy = true
  try {
    if (calm.matches) { put(at(rest)); await welcome(side); return }
    await (carried ?? fly(rest, side, 1500))
    letter.setAttribute('opacity', 0); await welcome(side)
    await fly(side, 1 - side, 3000); letter.setAttribute('opacity', 0); await welcome(1 - side)
    await fly(1 - side, rest, 1900, settle)
  } finally { busy = false }
}
addEventListener('letter', () => deliver())

// Carry it yourself. It hangs a little behind the hand, and swings back if you let go in the open.
const point = e => new DOMPoint(e.clientX, e.clientY).matrixTransform(svg.getScreenCTM().inverse())
let held
const near = p => { const d = doors.map(d => Math.hypot(d.x - p.x, d.y - p.y)), side = d[0] < d[1] ? 0 : 1; return { side, close: Math.max(0, 1 - d[side] / 330) } }
async function carry() {
  const home = at(rest), it = { ...home, vx: 0, vy: 0 }
  let last = await frame()
  while (held) {
    const now = await frame(), dt = Math.min(.032, (now - last) / 1000), grip = held; last = now
    if (!grip) break
    const to = grip.let ? home : grip, pull = grip.let ? 90 : 420, drag = grip.let ? 8.5 : 30
    it.vx += ((to.x - it.x) * pull - it.vx * drag) * dt; it.vy += ((to.y - it.y) * pull - it.vy * drag) * dt
    it.x += it.vx * dt; it.y += it.vy * dt
    const { side, close } = near(it)
    homes.forEach((h, i) => h.style.setProperty('--glow-now', !grip.let && i === side ? close * .9 : 0))
    it.turn += ((grip.let ? lean : lean * .3) + Math.max(-38, Math.min(38, it.vx * .028)) - it.turn) * Math.min(1, dt * 12)
    it.size += ((grip.let ? 1 : 1.08 - close * .5) - it.size) * Math.min(1, dt * 10)
    put(it)
    if (grip.let && (calm.matches || Math.hypot(it.x - home.x, it.y - home.y) + Math.hypot(it.vx, it.vy) * .05 < .6)) { held = undefined; put(home) }
    if (grip.drop !== undefined) {
      held = undefined
      const door = doors[grip.drop], from = { ...it }
      homes.forEach(h => h.style.setProperty('--glow-now', 0))
      return deliver(grip.drop, over(calm.matches ? 1 : 420, k => { const e = k * k; put({ x: from.x + (door.x - from.x) * e, y: from.y + (door.y - from.y) * e - Math.sin(k * Math.PI) * 26, turn: from.turn * (1 - e), size: from.size + (.14 - from.size) * e }, Math.min(1, (1 - k) * 6)) }))
    }
  }
}
letter.addEventListener('pointerdown', e => {
  if (busy || e.button) return
  e.preventDefault()
  const start = point(e), going = !!held, home = at(rest)
  letter.setPointerCapture(e.pointerId); document.documentElement.classList.add('held')
  held = { x: home.x, y: home.y }
  let moved = 0
  const move = e => { const p = point(e); moved = Math.max(moved, Math.hypot(p.x - start.x, p.y - start.y)); held = { x: home.x + p.x - start.x, y: home.y + p.y - start.y } }
  const end = e => {
    letter.removeEventListener('pointermove', move); letter.removeEventListener('pointerup', end); letter.removeEventListener('pointercancel', end)
    document.documentElement.classList.remove('held')
    if (moved < 5 && e.type === 'pointerup' && !going) { held = undefined; deliver(); return }
    const { side, close } = near(held)
    held = close > .5 && e.type === 'pointerup' ? { ...held, drop: side } : { ...held, let: true }
  }
  letter.addEventListener('pointermove', move); letter.addEventListener('pointerup', end); letter.addEventListener('pointercancel', end)
  if (!going) carry()
})

// It arrives along with you, drawing its path behind it.
async function arrive() {
  if (calm.matches || document.hidden || scrollY > 200) return
  busy = true
  trail.style.strokeDasharray = length; trail.style.strokeDashoffset = length; put(at(0), 0)
  const reach = t => { trail.style.strokeDashoffset = length * (1 - t) }
  await wait(250)
  await fly(0, rest, 2300, settle, reach)
  busy = false
  await over(900, k => reach(rest + (1 - rest) * settle(k)))
  trail.style.strokeDasharray = trail.style.strokeDashoffset = ''
}
arrive()
