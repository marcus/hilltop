package storage

import (
	"errors"
	"os"
	"path/filepath"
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
	target := filepath.Join(dir, "invite")
	if e := WritePrivate(target, []byte("fixture")); e != nil {
		t.Fatal(e)
	}
	if e := WritePrivate(target, []byte("replacement")); e == nil {
		t.Fatal("output overwritten")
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
	if e = lock(f); e != nil {
		t.Fatal(e)
	}
	if e = s.Update(&n, func() error { return nil }); e == nil {
		t.Fatal("external lock ignored")
	}
	unlock(f)
}
