package storage

import (
	"context"
	"os"
	"path/filepath"
)

// Changes subscribes before the initial read. A commit replaces state.json,
// so watch the containing directory, ignoring unrelated writes and temp files.
// A buffered edge always means "read the latest committed snapshot".
func (s File) Changes(ctx context.Context) (<-chan struct{}, error) {
	if err := PrivateDir(s.Dir); err != nil {
		return nil, err
	}
	path := filepath.Join(s.Dir, "state.json")
	events := make(chan struct{}, 1)
	var last os.FileInfo
	err := observeDirectory(ctx, s.Dir, func() {
		info, err := os.Lstat(path)
		if err != nil && !os.IsNotExist(err) {
			return
		}
		if info == nil && last == nil || info != nil && last != nil && os.SameFile(info, last) && info.ModTime() == last.ModTime() {
			return
		}
		last = info
		select {
		case events <- struct{}{}:
		default:
		}
	}, func() { close(events) })
	if err != nil {
		return nil, err
	}
	return events, nil
}
