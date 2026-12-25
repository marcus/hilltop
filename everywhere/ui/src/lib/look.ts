import clearDay from '../from-apps/clear-day.json'
import type { Look } from './types'

/** Every color on screen, by the names in Theme.swift. Omarchy's come from hilltop, and Clear Day is Hilltop's own. */
export function colorsOf(look: Look, darkSystem: boolean): Record<string, string> {
  // A theme's red is one that can be read on its page, so the page can be read on it.
  if (look.colors) return { ...look.colors, destructive: look.colors.alert!, onDestructive: look.colors.page! }
  const c = darkSystem ? clearDay.dark : clearDay.light
  return { ...c, onButton: '#ffffff', destructive: '#b3261e', onDestructive: '#ffffff', hover: `color-mix(in srgb, ${c.sidebar}, ${c.ink} 5%)`, selectionInk: c.ink, selectionSecondary: c.secondary, selectionAccent: c.accent }
}

/** The colors as CSS, for everything or for one picture. */
export const cssOf = (colors: Record<string, string>) => Object.entries(colors).map(([name, value]) => ['--' + name.replace(/[A-Z]/g, c => '-' + c.toLowerCase()), value] as const)

export function wear(look: Look, darkSystem: boolean, step: number, still: boolean) {
  const root = document.documentElement
  root.classList.toggle('less-motion', still)
  for (const [name, value] of cssOf(colorsOf(look, darkSystem))) root.style.setProperty(name, value)
  // In a theme with a single color, a line shows what is a link.
  const { accent, ink } = colorsOf(look, darkSystem) as { accent: string; ink: string }, part = (c: string, i: number) => parseInt(c.slice(i, i + 2), 16)
  root.style.setProperty('--link-line', [1, 3, 5].reduce((n, i) => n + Math.abs(part(accent, i) - part(ink, i)), 0) < 60 ? 'underline' : 'none')
  // Links on the welcome painting, which has the same colors whatever the page has.
  root.style.setProperty('--way', look.colors ? accent : darkSystem ? '#a5d3ff' : '#0d509f')
  root.style.setProperty('--round', String(look.round))
  // Reading and writing use the full size. Everything else grows more slowly.
  const text = 1.1 ** step
  root.style.setProperty('--text', String(text)); root.style.setProperty('--chrome', String(Math.sqrt(text)))
  root.style.colorScheme = (look.colors ? look.dark : darkSystem) ? 'dark' : 'light'
}
