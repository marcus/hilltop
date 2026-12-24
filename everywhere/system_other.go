//go:build !linux || server

package main

// Stage 1 is Omarchy. Elsewhere this is a window to work on the screens in.
const notifies = false

func (h *Hilltop) tray(func()) { h.leaving.Store(true) }
