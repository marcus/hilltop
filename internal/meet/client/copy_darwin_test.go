package client

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"

	"golang.org/x/sys/unix"
)

// macOS keeps some files compressed, and they read as empty without the flag
// that says so.
func TestACopyOfACompressedFile(t *testing.T) {
	small, copied := "/Library/Documentation/Acknowledgements.rtf", filepath.Join(t.TempDir(), "copied")
	want, _ := os.ReadFile(small)
	var st unix.Stat_t
	if unix.Lstat(small, &st) != nil || st.Flags&unix.UF_COMPRESSED == 0 {
		t.Skip("there is none on this Mac")
	}
	if err := copyFile(copied, small); err != nil {
		t.Fatal(err)
	}
	if got, _ := os.ReadFile(copied); !bytes.Equal(got, want) {
		t.Fatalf("%d of %d bytes", len(got), len(want))
	}
}
