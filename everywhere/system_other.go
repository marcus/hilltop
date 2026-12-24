//go:build !linux || server

package main

import "github.com/wailsapp/wails/v3/pkg/application"

// Stage 1 is Omarchy. Elsewhere this is a window to work on the screens in.
const notifies = false

func (h *Hilltop) tray(func()) { h.leaving.Store(true) }

func inFront(*application.WebviewWindow, func(bool)) bool { return true }
