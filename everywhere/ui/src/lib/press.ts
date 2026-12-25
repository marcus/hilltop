/** Pressing a button leaves the keyboard where it is. */
export const stays = (e: MouseEvent) => e.preventDefault()

/** What was just pressed makes way for something else. The second press of two wasn't meant for that. */
export function onlyOnce() {
  const second = (e: MouseEvent) => { if (e.detail > 1) { e.preventDefault(); e.stopPropagation() } }
  addEventListener('click', second, true)
  setTimeout(() => removeEventListener('click', second, true), 700)
}
