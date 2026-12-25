package look

import (
	"bytes"
	"context"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strconv"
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
	l.Round, l.Still = windows()
	return l
}

// windows says how Hyprland draws them. Omarchy's own are square, and then so is
// everything in this one. Its switch for animations is only heard here: the web
// view asks GTK, which Omarchy doesn't tell.
func windows() (round float64, still bool) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	out, _ := exec.CommandContext(ctx, "hyprctl", "-j", "--batch", "getoption decoration:rounding ; getoption animations:enabled").Output()
	corners := 0
	for all := json.NewDecoder(bytes.NewReader(out)); ; {
		var option struct {
			Option string
			Int    int
			Bool   *bool
		}
		if all.Decode(&option) != nil {
			break
		}
		switch option.Option {
		case "decoration:rounding":
			corners = option.Int
		case "animations:enabled":
			still = option.Int == 0 && (option.Bool == nil || !*option.Bool)
		}
	}
	if n, err := strconv.Atoi(os.Getenv("HILLTOP_CORNERS")); err == nil {
		corners = n // for pictures and tests
	}
	return min(float64(corners)/12, 1), still
}

// Watch calls changed with each new look, until ctx ends.
func Watch(ctx context.Context, changed func(Look)) {
	dir := folder()
	if dir == "" {
		return
	}
	home, _ := os.UserHomeDir()
	stirred, err := observe(ctx, dir, filepath.Join(home, ".local/state/omarchy/toggles/hypr"))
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
