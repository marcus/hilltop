//go:build !darwin

package client

// Only macOS has such a mark. Elsewhere a file is saved without permission to
// run, like any download.
func markDownloaded(string) error { return nil }
