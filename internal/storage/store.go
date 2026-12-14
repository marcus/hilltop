// Package storage provides the single persistence boundary used by clients and relay.
package storage

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"syscall"
)

// Store supplies committed snapshots and serialized updates. Pass a fresh destination.
// A failing update callback never commits. Updates cannot nest.
type Store interface {
	Read(any) error
	Update(any, func() error) error
}

type File struct{ Dir string }

func PrivateDir(path string) error {
	if err := os.MkdirAll(path, 0700); err != nil {
		return errors.New("cannot create private directory")
	}
	st, err := os.Lstat(path)
	if err != nil || !st.IsDir() || st.Mode()&os.ModeSymlink != 0 || st.Mode().Perm()&0077 != 0 {
		return errors.New("state directory must be a real private directory (0700)")
	}
	return nil
}

func checkFile(path string) error {
	st, err := os.Lstat(path)
	if err != nil {
		return err
	}
	if !st.Mode().IsRegular() || st.Mode().Perm()&0077 != 0 {
		return errors.New("file must be regular and private (0600)")
	}
	return nil
}

// ReadPrivate refuses symlinks and files readable by other users. Paths never enter errors.
func ReadPrivate(path string) ([]byte, error) {
	f, err := os.OpenFile(path, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, errors.New("cannot read private file; require an existing regular 0600 file")
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil || !st.Mode().IsRegular() || st.Mode().Perm()&0077 != 0 {
		return nil, errors.New("file must be regular and private (0600)")
	}
	b, err := io.ReadAll(io.LimitReader(f, (64<<20)+1))
	if len(b) > 64<<20 {
		return nil, errors.New("private file exceeds size limit")
	}
	if err != nil {
		return nil, errors.New("cannot read private file")
	}
	return b, nil
}

// WritePrivate creates a new file only, refusing to overwrite an invite or follow a symlink.
func WritePrivate(path string, data []byte) error {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return errors.New("cannot create private output; choose a new path in a private directory")
	}
	ok := false
	defer func() {
		f.Close()
		if !ok {
			os.Remove(path)
		}
	}()
	if _, err = f.Write(data); err == nil {
		err = f.Sync()
	}
	if err != nil {
		return errors.New("cannot write private output")
	}
	ok = true
	return nil
}

// Read opens the last atomically renamed snapshot, even during a network sync.
func (s File) Read(value any) error {
	if err := PrivateDir(s.Dir); err != nil {
		return err
	}
	return s.load(value)
}

func (s File) load(value any) error {
	path := filepath.Join(s.Dir, "state.json")
	if _, err := os.Lstat(path); err == nil {
		b, err := ReadPrivate(path)
		if err != nil {
			return err
		}
		// Refuse another store's schema before an update can replace its snapshot.
		dec := json.NewDecoder(bytes.NewReader(b))
		dec.DisallowUnknownFields()
		if dec.Decode(value) != nil || dec.Decode(new(any)) != io.EOF {
			return errors.New("invalid state; preserve directory for recovery")
		}
	} else if !os.IsNotExist(err) {
		return errors.New("cannot inspect state")
	}
	return nil
}

func (s File) Update(value any, fn func() error) error {
	if err := PrivateDir(s.Dir); err != nil {
		return err
	}
	lockPath := filepath.Join(s.Dir, "lock")
	f, err := os.OpenFile(lockPath, os.O_CREATE|os.O_RDWR|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return errors.New("cannot open state lock")
	}
	defer f.Close()
	if err := checkFile(lockPath); err != nil {
		return errors.New("state lock must be private")
	}
	// Fail rather than hanging behind another CLI. A retry is safe and scriptable.
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		return errors.New("state busy; retry after the other command finishes")
	}
	defer syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
	path := filepath.Join(s.Dir, "state.json")
	if err := s.load(value); err != nil {
		return err
	}
	before, err := json.Marshal(value)
	if err != nil {
		return errors.New("cannot encode state")
	}
	if err := fn(); err != nil {
		return err
	}
	b, err := json.Marshal(value)
	if err != nil {
		return errors.New("cannot encode state")
	}
	if bytes.Equal(before, b) {
		return nil
	}
	if len(b) > 64<<20 {
		return errors.New("state exceeds size limit")
	}
	tmp, err := os.CreateTemp(s.Dir, ".state-")
	if err != nil {
		return errors.New("cannot stage state")
	}
	name := tmp.Name()
	defer os.Remove(name)
	if _, err = tmp.Write(b); err == nil {
		err = tmp.Sync()
	}
	closeErr := tmp.Close()
	if err == nil {
		err = closeErr
	}
	if err == nil {
		err = os.Rename(name, path)
	}
	if err != nil {
		return errors.New("cannot commit state")
	}
	d, err := os.Open(s.Dir)
	if err != nil {
		return fmt.Errorf("cannot open state directory for sync")
	}
	defer d.Close()
	if err := d.Sync(); err != nil {
		return errors.New("cannot sync state directory")
	}
	return nil
}
