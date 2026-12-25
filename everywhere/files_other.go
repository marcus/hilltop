//go:build !linux || server

package main

import (
	"os"
	"path/filepath"

	"github.com/wailsapp/wails/v3/pkg/application"
)

// Until stage 3, Windows opens and saves files, and takes what is chosen. A
// page with no window can't do more.

func takeAndGive(*Hilltop, *application.WebviewWindow) {}
func pasted() []string                                 { return nil }
func copyFile(string, []byte) bool                     { return false }
func grip(name, small string, file func() string)      {}
func open(h *Hilltop, path string) error               { return h.app.Browser.OpenFile(path) }

func downloads() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "Downloads")
}
