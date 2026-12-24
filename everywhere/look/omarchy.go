package look

import (
	"context"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"time"
)

// Omarchy keeps the theme in use here. Before version 4 it was in the second place.
var places = []string{".local/state/omarchy/current", ".config/omarchy/current"}

func folder() string {
	if dir := os.Getenv("HILLTOP_THEME"); dir != "" {
		return dir // for pictures and tests: a folder with theme/colors.toml in it
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return ""
	}
	for _, p := range places {
		if dir := filepath.Join(home, p); exists(filepath.Join(dir, "theme", "colors.toml")) {
			return dir
		}
	}
	return ""
}

func exists(path string) bool { _, err := os.Stat(path); return err == nil }

// Now is the look at this moment.
func Now() Look {
	dir := folder()
	if dir == "" {
		return Look{Round: 1}
	}
	name, _ := os.ReadFile(filepath.Join(dir, "theme.name"))
	l, ok := read(filepath.Join(dir, "theme", "colors.toml"), strings.TrimSpace(string(name)))
	if !ok {
		return Look{Round: 1}
	}
	if l.Theme == "" {
		l.Theme = "omarchy"
	}
	l.Round = round(corners())
	return l
}

// round compares the corners of windows here with the ones Hilltop is drawn
// with. Omarchy's own windows are square, and then so is everything in this one.
func round(corners int) float64 { return min(float64(corners)/12, 1) }

func corners() int {
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	if n := os.Getenv("HILLTOP_CORNERS"); n != "" {
		var v int
		json.Unmarshal([]byte(n), &v)
		return v
	}
	var option struct{ Int int }
	out, err := exec.CommandContext(ctx, "hyprctl", "getoption", "decoration:rounding", "-j").Output()
	if err != nil || json.Unmarshal(out, &option) != nil {
		return 0
	}
	return option.Int
}

// Watch calls changed with each new look, until ctx ends.
func Watch(ctx context.Context, changed func(Look)) {
	dir := folder()
	if dir == "" {
		return
	}
	stirred, err := observe(ctx, dir)
	if err != nil {
		return
	}
	last := Now()
	go func() {
		// The colors come first. Hyprland hears about its corners a little later.
		waits := []time.Duration{50 * time.Millisecond, time.Second, 2 * time.Second}
		for next := len(waits); ; {
			var again <-chan time.Time
			if next < len(waits) {
				again = time.After(waits[next])
			}
			select {
			case _, more := <-stirred:
				if !more {
					return
				}
				next = 0
			case <-again:
				next++
				if now := Now(); now.Theme != "" && !reflect.DeepEqual(now, last) {
					last = now
					changed(now)
				}
			}
		}
	}()
}
