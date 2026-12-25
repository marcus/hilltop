import { cubicOut } from 'svelte/easing'

// The times in Theme.swift. With less motion asked for, everything is there at once.
export const still = () => matchMedia('(prefers-reduced-motion: reduce)').matches
export const quick = () => ({ duration: still() ? 0 : 160, easing: cubicOut })
export const slide = () => ({ duration: still() ? 0 : 240, easing: cubicOut })
