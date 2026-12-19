//go:build !ios

package client

import (
	"fmt"
	"time"

	"golang.org/x/sys/unix"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// markDownloaded tells macOS that a file came from the internet, as a browser
// does, so it is checked before it can run. 0081 is the plain form of the
// mark: downloaded, and not yet approved by anyone.
func markDownloaded(path string) error {
	id := cryptokit.ID()
	mark := fmt.Sprintf("0081;%08x;Hilltop;%s-%s-%s-%s-%s", time.Now().Unix(), id[:8], id[8:12], id[12:16], id[16:20], id[20:])
	return unix.Setxattr(path, "com.apple.quarantine", []byte(mark), 0)
}
