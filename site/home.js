document.documentElement.classList.add('js')
/** Something went out: the letter on the hill goes too. */
const sent = () => dispatchEvent(new Event('letter'))

for (const button of document.querySelectorAll('[data-copy]')) {
  const label = button.querySelector('span'), before = label.textContent
  label.setAttribute('aria-live', 'polite')
  let back
  button.addEventListener('click', async () => {
    const source = document.getElementById(button.dataset.copy)
    try {
      await navigator.clipboard.writeText(source.textContent)
      label.textContent = 'Copied'; button.classList.add('done')
      if (button.closest('.get')) sent()
    } catch {
      getSelection().selectAllChildren(source)
      label.textContent = 'Selected for copying'
    }
    clearTimeout(back)
    back = setTimeout(() => { label.textContent = before; button.classList.remove('done') }, 2500)
  })
}

const get = document.getElementById('get')
if (get) {
  // The app for this device is the big button, and the others are icons.
  const agent = navigator.userAgent
  const here = /iPhone|iPod/.test(agent) ? 'iphone' : /Android/.test(agent) ? 'android' : /Windows NT/.test(agent) ? 'windows' : /Linux|X11/.test(agent) ? 'linux' : 'mac'
  const main = get.querySelector(`[data-cta="${here}"]`) ?? get.querySelector('[data-cta]')
  for (const cta of get.querySelectorAll('[data-cta]')) cta.hidden = cta !== main
  for (const way of get.querySelectorAll('[data-way]')) way.hidden = way.dataset.way === main.dataset.cta
  for (const it of get.querySelectorAll('[data-on]')) it.hidden = (it.dataset.on === 'phone') !== (here === 'android')

  // What it needs shows while you point at it.
  const note = get.querySelector('.note'), [, more] = note.children
  let after
  const say = words => { if (words) more.textContent = words; note.classList.toggle('says-more', !!words) }
  for (const it of get.querySelectorAll('[data-note]')) {
    const tell = () => { if (!after) say(it.dataset.note) }, stop = () => { if (!after) say() }
    it.addEventListener('pointerenter', e => { if (e.pointerType === 'mouse') tell() })
    it.addEventListener('pointerleave', stop)
    it.addEventListener('focus', () => { if (it.matches(':focus-visible')) tell() })
    it.addEventListener('blur', stop)
  }

  // Each icon opens what you need for it, right there.
  const doors = [...get.querySelectorAll('a[href^="#"]')], panelOf = door => document.getElementById(door.dataset.opens ?? door.hash.slice(1))
  let shown
  const close = () => {
    if (!shown) return
    const { door, panel } = shown; shown = undefined
    panel.classList.remove('open'); door.setAttribute('aria-expanded', 'false')
    if (panel.contains(document.activeElement)) door.focus({ preventScroll: true })
    if (location.hash === door.hash) history.replaceState(null, '', location.pathname + location.search)
  }
  const show = door => {
    const again = shown?.door === door
    close()
    if (again) return
    const panel = panelOf(door), at = door.getBoundingClientRect(), box = get.getBoundingClientRect(), left = box.left + (box.width - panel.offsetWidth) / 2
    panel.style.setProperty('--at', Math.max(34, Math.min(panel.offsetWidth - 34, at.left + at.width / 2 - left)) + 'px')
    panel.style.setProperty('--under', door.offsetTop + door.offsetHeight + 16 + 'px')
    panel.classList.add('open'); door.setAttribute('aria-expanded', 'true')
    shown = { door, panel }
    // Someone with a keyboard goes on inside it.
    if (door.matches(':focus-visible')) panel.focus({ preventScroll: true })
  }
  for (const door of doors) {
    door.setAttribute('role', 'button'); door.setAttribute('aria-expanded', 'false'); door.setAttribute('aria-controls', door.hash.slice(1))
    door.addEventListener('click', e => { e.preventDefault(); show(door) })
    door.addEventListener('keydown', e => { if (e.key === ' ') { e.preventDefault(); show(door) } })
  }
  addEventListener('keydown', e => { if (e.key === 'Escape') close() })
  addEventListener('pointerdown', e => { if (shown && !shown.panel.contains(e.target) && !shown.door.contains(e.target)) close() })
  // A link to one of them opens it.
  const follow = () => {
    const door = doors.find(d => !d.hidden && d.hash === location.hash)
    if (door && shown?.door !== door) show(door)
  }
  follow()
  addEventListener('hashchange', follow)

  // A download says that it began, and what comes next.
  main.addEventListener('click', () => {
    if (!main.dataset.after) return
    if (main.dataset.opens && shown?.door !== main) show(main)
    main.classList.add('done'); clearTimeout(after)
    after = setTimeout(() => { after = undefined; main.classList.remove('done'); say() }, 9000)
    say(main.dataset.after); sent()
  })
  main.addEventListener('pointermove', e => {
    const box = main.getBoundingClientRect()
    main.style.setProperty('--x', e.clientX - box.left + 'px'); main.style.setProperty('--y', e.clientY - box.top + 'px')
  })

  // The icons rise to meet the pointer.
  const ways = get.querySelector('.ways'), still = matchMedia('(prefers-reduced-motion: reduce)')
  const rise = x => { for (const way of ways.children) { const box = way.getBoundingClientRect(); way.style.setProperty('--near', x === undefined ? 0 : Math.max(0, 1 - Math.abs(x - box.left - box.width / 2) / 130).toFixed(3)) } }
  ways.addEventListener('pointermove', e => { if (e.pointerType === 'mouse' && !still.matches) rise(e.clientX) })
  ways.addEventListener('pointerleave', () => rise())
}

// A link to a question opens it.
const open = () => { const d = location.hash && document.getElementById(location.hash.slice(1)); if (d?.tagName === 'DETAILS') d.open = true }
open()
addEventListener('hashchange', open)
