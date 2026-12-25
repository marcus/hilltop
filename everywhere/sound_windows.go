//go:build !server

package main

import (
	"unsafe"

	"golang.org/x/sys/windows"
)

var playSound = windows.NewLazySystemDLL("winmm.dll").NewProc("PlaySoundW")

// Play plays one of Hilltop's sounds, or the system's own for a message. A new
// one takes the place of the last.
func (h *Hilltop) Play(sound string) {
	const async, noDefault, memory, alias = 0x1, 0x2, 0x4, 0x10000
	h.mu.Lock()
	defer h.mu.Unlock()
	if sound == "system" {
		name, _ := windows.UTF16PtrFromString("Notification.IM")
		playSound.Call(uintptr(unsafe.Pointer(name)), 0, async|noDefault|alias)
		return
	}
	b, err := sounds.ReadFile("sounds/" + sound + ".wav")
	if err != nil || len(b) == 0 {
		return
	}
	playSound.Call(0, 0, 0) // the last one is still being read from
	h.playing = b
	playSound.Call(uintptr(unsafe.Pointer(&b[0])), 0, async|noDefault|memory)
}
