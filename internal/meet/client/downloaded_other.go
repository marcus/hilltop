//go:build (!darwin && !windows) || ios

package client

// Only macOS has such a mark. Elsewhere a file is saved without permission to
// run, like any download. An iPhone never runs one, and may refuse the mark.
func markDownloaded(string) error { return nil }
