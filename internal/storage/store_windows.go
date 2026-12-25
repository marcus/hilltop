package storage

import (
	"errors"
	"io/fs"
	"os"

	"golang.org/x/sys/windows"
)

const nonblock = 0

// private is always true. Windows has no permission bits: Go reports the same
// ones for every folder. What keeps others out is that the profile is inside
// the person's own folder, which other accounts can't open.
func private(fs.FileInfo) bool { return true }

// openReal opens the file itself and never one that a link at this path leads to.
func openReal(path string, flag int, perm fs.FileMode) (*os.File, error) {
	if st, err := os.Lstat(path); err == nil && !st.Mode().IsRegular() {
		return nil, errors.New("not a regular file")
	}
	return os.OpenFile(path, flag, perm)
}

// lock takes the file for this process or fails at once.
func lock(f *os.File) error {
	return windows.LockFileEx(windows.Handle(f.Fd()), windows.LOCKFILE_EXCLUSIVE_LOCK|windows.LOCKFILE_FAIL_IMMEDIATELY, 0, 1, 0, new(windows.Overlapped))
}
func unlock(f *os.File) {
	windows.UnlockFileEx(windows.Handle(f.Fd()), 0, 1, 0, new(windows.Overlapped))
}

// syncDir does nothing. A folder can't be flushed on Windows, and NTFS keeps a journal of renames.
func syncDir(string) error { return nil }
