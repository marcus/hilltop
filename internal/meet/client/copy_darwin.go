package client

import (
	"os"

	"golang.org/x/sys/unix"
)

// copyFile makes a new file with what is in another, and never writes over
// one. On a Mac's own disks it takes no time and no room until either changes.
func copyFile(to, from string) error {
	switch err := unix.Clonefile(from, to, 0); err {
	case nil:
		// It came with everything about the original, such as being locked. How
		// the system compressed it has to stay, or it would read as empty.
		var st unix.Stat_t
		if err := unix.Lstat(to, &st); err != nil {
			return err
		}
		unix.Chflags(to, int(st.Flags&unix.UF_COMPRESSED))
		return os.Chmod(to, 0600)
	case unix.EEXIST:
		return os.ErrExist
	}
	return copyBytes(to, from)
}
