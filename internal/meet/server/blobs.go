package server

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/storage"
)

// Blobs keeps sealed files outside the database and its backups. A file is a
// set of numbered pieces. Each is written whole or not at all and never
// changes, so object storage can stand in for the disk.
type Blobs interface {
	// Put writes one piece of exactly size bytes.
	Put(chat, file string, n int, r io.Reader, size int64) error
	// Get opens one piece. A missing one is os.ErrNotExist.
	Get(chat, file string, n int) (io.ReadCloser, int64, error)
	Delete(chat, file string) error
	DeleteChat(chat string) error
	// Each visits every file held.
	Each(func(chat, file string)) error
	// Room is how many bytes can still be written, or a negative number when
	// nothing here can tell.
	Room() int64
}

var errShort = errors.New("the piece ended early")

// disk is the Blobs of a server with one disk: <dir>/<chat>/<file>/<n>.
type disk struct{ dir string }

// newDisk uses a private directory beside the database.
func newDisk(dir string) (disk, error) { return disk{dir}, storage.PrivateDir(dir) }

// path refuses anything but the IDs this server makes rows for, so that no
// request can name a place outside the directory.
func (d disk) path(chat, file string) (string, error) {
	if !proto.ValidID(chat, 16) || !proto.ValidID(file, 16) {
		return "", os.ErrNotExist
	}
	return filepath.Join(d.dir, chat, file), nil
}

func (d disk) Put(chat, file string, n int, r io.Reader, size int64) error {
	dir, err := d.path(chat, file)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".part-")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	// One byte more than expected is enough to know it is too long.
	got, err := io.Copy(tmp, io.LimitReader(r, size+1))
	if err == nil && got != size {
		err = errShort
	}
	if err == nil {
		err = tmp.Sync()
	}
	if e := tmp.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return os.Rename(tmp.Name(), filepath.Join(dir, fmt.Sprint(n)))
}

func (d disk) Get(chat, file string, n int) (io.ReadCloser, int64, error) {
	dir, err := d.path(chat, file)
	if err != nil {
		return nil, 0, err
	}
	f, err := os.Open(filepath.Join(dir, fmt.Sprint(n)))
	if err != nil {
		return nil, 0, err
	}
	st, err := f.Stat()
	if err != nil {
		f.Close()
		return nil, 0, err
	}
	return f, st.Size(), nil
}

func (d disk) Delete(chat, file string) error {
	dir, err := d.path(chat, file)
	if err != nil {
		return err
	}
	err = os.RemoveAll(dir)
	os.Remove(filepath.Dir(dir)) // only when it was the chat's last
	return err
}

func (d disk) DeleteChat(chat string) error {
	if !proto.ValidID(chat, 16) {
		return os.ErrNotExist
	}
	return os.RemoveAll(filepath.Join(d.dir, chat))
}

func (d disk) Each(fn func(chat, file string)) error {
	chats, err := os.ReadDir(d.dir)
	if err != nil {
		return err
	}
	for _, c := range chats {
		files, _ := os.ReadDir(filepath.Join(d.dir, c.Name()))
		for _, f := range files {
			fn(c.Name(), f.Name())
		}
	}
	return nil
}

func (d disk) Room() int64 { return freeSpace(d.dir) }
