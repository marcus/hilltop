package storage

import (
	"errors"
	"os"
	"path/filepath"
	"syscall"
	"testing"
)

func TestAtomicRollbackAndPrivateFiles(t *testing.T) {
	dir := t.TempDir() + "/private"
	s := File{Dir: dir}
	var value struct{ N int }
	if e := s.Update(&value, func() error { value.N = 7; return nil }); e != nil {
		t.Fatal(e)
	}
	if e := s.Update(&value, func() error { value.N = 9; return errors.New("cancel") }); e == nil {
		t.Fatal("expected rollback")
	}
	if e := s.Update(&value, func() error {
		if value.N != 7 {
			t.Fatal("failed transaction leaked")
		}
		return nil
	}); e != nil {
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
	if e := WritePrivate(target, []byte("replacement")); e == nil {
		t.Fatal("output overwritten")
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
func TestConcurrentWriterRefusedAndLockReleased(t *testing.T) {
	s := File{Dir: t.TempDir() + "/private"}
	var n int
	e := s.Update(&n, func() error {
		var other int
		if e := s.Update(&other, func() error { return nil }); e == nil {
			t.Fatal("concurrent transaction accepted")
		}
		return nil
	})
	if e != nil {
		t.Fatal(e)
	}
	if e = s.Update(&n, func() error { return nil }); e != nil {
		t.Fatal("lock leaked", e)
	}
	// A second process obeys the same advisory lock used by independent CLI calls.
	f, e := os.OpenFile(filepath.Join(s.Dir, "lock"), os.O_RDWR, 0600)
	if e != nil {
		t.Fatal(e)
	}
	defer f.Close()
	if e = syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); e != nil {
		t.Fatal(e)
	}
	if e = s.Update(&n, func() error { return nil }); e == nil {
		t.Fatal("external lock ignored")
	}
	syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
}
