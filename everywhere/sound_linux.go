//go:build !server

package main

import (
	"context"
	"embed"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

//go:embed sounds
var sounds embed.FS

// Play plays one of Hilltop's sounds, or the system's own for a message. Few
// notification services on Linux play any, so Hilltop does. A new one takes the
// place of the last.
func (h *Hilltop) Play(sound string) {
	var player string
	for _, p := range []string{"pw-play", "paplay", "aplay"} {
		if player, _ = exec.LookPath(p); player != "" {
			break
		}
	}
	file := open(sound)
	if player == "" || file == nil {
		return
	}
	ctx, stop := context.WithTimeout(context.Background(), 10*time.Second)
	h.mu.Lock()
	if h.hush != nil {
		h.hush()
	}
	h.hush = stop
	h.mu.Unlock()
	c := exec.CommandContext(ctx, player, "/proc/self/fd/3")
	c.ExtraFiles = []*os.File{file}
	go func() {
		defer stop()
		defer file.Close()
		c.Run()
	}()
}

// open finds a sound. One of Hilltop's own goes through a file without a name,
// which is gone when it has been played.
func open(sound string) *os.File {
	if sound == "system" {
		dirs := os.Getenv("XDG_DATA_DIRS")
		if dirs == "" {
			dirs = "/usr/local/share:/usr/share"
		}
		for _, dir := range strings.Split(dirs, ":") {
			if f, err := os.Open(filepath.Join(dir, "sounds/freedesktop/stereo/message-new-instant.oga")); err == nil {
				return f
			}
		}
		sound = "chirp"
	}
	b, err := sounds.ReadFile("sounds/" + sound + ".wav")
	if err != nil {
		return nil
	}
	f, err := os.CreateTemp("", "hilltop-")
	if err != nil {
		return nil
	}
	os.Remove(f.Name())
	if _, err := f.Write(b); err != nil {
		f.Close()
		return nil
	}
	return f
}

// silenced is true while Omarchy has been told not to disturb. It holds the
// notification back, and the sound is held back with it.
func silenced() bool {
	ctx, stop := context.WithTimeout(context.Background(), time.Second)
	defer stop()
	out, _ := exec.CommandContext(ctx, "omarchy-shell", "notifications", "isDnd").Output()
	return strings.TrimSpace(string(out)) == "on"
}
