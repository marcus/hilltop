//go:build !windows

package storage

import (
	"os"
	"path/filepath"
	"syscall"
	"testing"
)

func TestOnlyThePersonCanReadPrivateFiles(t *testing.T) {
	dir := t.TempDir() + "/private"
	s := File{Dir: dir}
	var n int
	if e := s.Update(&n, func() error { n = 1; return nil }); e != nil {
		t.Fatal(e)
	}
	for _, name := range []string{"state.json", "lock"} {
		st, e := os.Stat(filepath.Join(dir, name))
		if e != nil || st.Mode().Perm() != 0600 {
			t.Fatal("state permissions")
		}
	}
	target := filepath.Join(dir, "invite")
	if e := WritePrivate(target, []byte("fixture")); e != nil {
		t.Fatal(e)
	}
	link := filepath.Join(dir, "link")
	if e := os.Symlink(target, link); e != nil {
		t.Fatal(e)
	}
	if _, e := ReadPrivate(link); e == nil {
		t.Fatal("followed secret symlink")
	}
	fifo := filepath.Join(dir, "fifo")
	if e := syscall.Mkfifo(fifo, 0600); e != nil {
		t.Fatal(e)
	}
	if _, e := ReadPrivate(fifo); e == nil {
		t.Fatal("read nonregular private input")
	}
	os.Chmod(target, 0644)
	if _, e := ReadPrivate(target); e == nil {
		t.Fatal("read public secret")
	}
}
