import clearDay from '../from-apps/clear-day.json'
import type { Look } from './types'

/** Every color on screen, by the names in Theme.swift. Omarchy's come from hilltop, and Clear Day is Hilltop's own. */
export function colorsOf(look: Look, darkSystem: boolean): Record<string, string> {
  if (look.colors) return look.colors
  const c = darkSystem ? clearDay.dark : clearDay.light
  return { ...c, onButton: '#ffffff', hover: `color-mix(in srgb, ${c.sidebar}, ${c.ink} 5%)`, selectionInk: c.ink, selectionSecondary: c.secondary, selectionAccent: c.accent }
}

export function wear(look: Look, darkSystem: boolean, step: number) {
  const root = document.documentElement
  for (const [name, value] of Object.entries(colorsOf(look, darkSystem))) root.style.setProperty('--' + name.replace(/[A-Z]/g, c => '-' + c.toLowerCase()), value)
  root.style.setProperty('--round', String(look.round))
  // Reading and writing use the full size. Everything else grows more slowly.
  const text = 1.1 ** step
  root.style.setProperty('--text', String(text)); root.style.setProperty('--chrome', String(Math.sqrt(text)))
  root.style.colorScheme = (look.colors ? look.dark : darkSystem) ? 'dark' : 'light'
}
