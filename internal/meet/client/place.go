package client

import (
	"crypto/sha256"
	"io"
	"os"

	"github.com/marcus/hilltop/internal/meet/picture"
)

// leavePlace takes out where a photo was taken before anyone gets it. draft is
// our own copy, so the file that was chosen stays as it is.
func (a *Attachment) leavePlace(draft string) error {
	changed, err := picture.RemovePlace(draft)
	if err != nil || !changed {
		return err
	}
	f, err := os.Open(draft)
	if err != nil {
		return err
	}
	defer f.Close()
	h := sha256.New()
	a.Size, err = io.Copy(h, f)
	a.SHA256 = h.Sum(nil)
	return err
}
