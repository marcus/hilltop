//go:build !linux

package look

import (
	"context"
	"os"
	"path/filepath"
	"time"
)

// Omarchy is Linux. This is only for working on the screens elsewhere.
func observe(ctx context.Context, dir string, _ ...string) (<-chan struct{}, error) {
	stirred := make(chan struct{}, 1)
	go func() {
		defer close(stirred)
		var last time.Time
		for ctx.Err() == nil {
			if st, err := os.Stat(filepath.Join(dir, "theme", "colors.toml")); err == nil && st.ModTime() != last {
				last = st.ModTime()
				stirred <- struct{}{}
			}
			time.Sleep(300 * time.Millisecond)
		}
	}()
	return stirred, nil
}
