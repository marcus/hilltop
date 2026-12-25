package main

import (
	"archive/zip"
	"context"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/picture"
)

// What waits in a message box. Hilltop takes a copy at once, so it survives a
// quit and whatever happens to the original: <profile>/waiting/<id>/<name>.
// The same rules as WaitingFile.swift.

const (
	largestFile = 100 << 20
	// A folder this large isn't worth compressing to find out.
	largestFolder = 1 << 30
)

// WaitingFile is a file in a message box, not sent yet.
type WaitingFile struct {
	ID     string `json:"id"`
	Name   string `json:"name,omitempty"`
	Path   string `json:"path,omitempty"`
	Size   int64  `json:"size"`
	Width  int    `json:"width,omitempty"` // of a picture, the right way up
	Height int    `json:"height,omitempty"`
	URL    string `json:"url,omitempty"`
	// What was drawn on it, if anything was. See marks.go.
	Marks *Marks `json:"marks,omitempty"`
	// Marks that couldn't be written down. It isn't sent without them, and it
	// opens with them.
	Unkept json.RawMessage `json:"unkept,omitempty"`
	Outcome
}

var plainID = regexp.MustCompile(`^[0-9a-f]{32}$`)

func room() string { return filepath.Join(profile(), "waiting") }

// TakeIn copies a file, or a folder as a zip, for the message being written.
func (h *Hilltop) TakeIn(id, path string) WaitingFile {
	if !plainID.MatchString(id) {
		return WaitingFile{Outcome: Outcome{unfinished()}}
	}
	ctx, stop := context.WithCancel(context.Background())
	defer stop()
	h.mu.Lock()
	if h.taking == nil {
		h.taking = map[string]context.CancelFunc{}
	}
	h.taking[id] = stop
	h.mu.Unlock()
	f, err := take(ctx, id, path)
	h.mu.Lock()
	if err == nil {
		err = ctx.Err() // it was finished, and still nobody wants it
	}
	if err == nil {
		h.show(&f)
	}
	delete(h.taking, id)
	h.mu.Unlock()
	if filepath.Dir(filepath.Dir(path)) == arriving() {
		os.RemoveAll(filepath.Dir(path)) // a picture from the clipboard, and only ours
	}
	if err != nil {
		os.RemoveAll(filepath.Join(room(), id))
		var p *Problem
		if !errors.As(err, &p) {
			p = unfinished()
		}
		return WaitingFile{ID: id, Outcome: Outcome{p}}
	}
	return f
}

func (h *Hilltop) show(f *WaitingFile) {
	if f.Width > 0 {
		f.URL = h.album.add(&h.album.waiting, f.ID, f.Path)
		if about, err := os.Stat(f.Path); err == nil {
			f.URL += "?" + strconv.FormatInt(about.ModTime().UnixNano(), 36) // drawn on, it is another picture
		}
	}
}

func take(ctx context.Context, id, path string) (WaitingFile, error) {
	f := WaitingFile{ID: id}
	folder := filepath.Join(room(), id)
	name := client.FileName(filepath.Base(path), "")
	unreadable := &Problem{"no_file", "Hilltop can’t read " + name + "."}
	if err := os.MkdirAll(folder, 0700); err != nil {
		return f, noRoom
	}
	// Looked at before it is opened, because opening a pipe would wait.
	about, err := os.Stat(path)
	switch {
	case err != nil:
		return f, unreadable
	case about.IsDir():
		if real, err := filepath.EvalSymlinks(path); err == nil {
			path = real
		}
		f.Name = name + ".zip"
		f.Path = filepath.Join(folder, f.Name)
		if weight(ctx, path) > largestFolder {
			return f, &Problem{"too_large", name + " is too large. Hilltop sends files up to 100 MB."}
		}
		f.Size, err = compress(ctx, f.Path, path, name)
	case !about.Mode().IsRegular():
		return f, unreadable
	case about.Size() > largestFile:
		return f, tooLarge(name, about.Size())
	default:
		f.Name = name
		f.Path = filepath.Join(folder, f.Name)
		f.Size, err = copyTo(f.Path, path, largestFile+1, ctx)
	}
	switch {
	case ctx.Err() != nil:
		return f, ctx.Err()
	case f.Size > largestFile:
		return f, tooLarge(f.Name, f.Size)
	case errors.Is(err, errWriting):
		return f, noRoom
	case err != nil:
		return f, unreadable
	}
	if src, err := os.Open(f.Path); err == nil {
		defer src.Close()
		if info, err := picture.LookReader(src); err == nil {
			f.Width, f.Height = info.Width, info.Height
		}
	}
	return f, nil
}

var noRoom = &Problem{"no_room_here", "Hilltop couldn’t make a copy of the file. Check that there’s room for it and try again."}

func tooLarge(name string, size int64) *Problem {
	return &Problem{"too_large", name + " is " + client.SizeText(size) + ". Hilltop sends files up to 100 MB."}
}

var errWriting = errors.New("couldn't write")

// writes tells a full disk from a file that can't be read.
type writes struct{ io.Writer }

func (w writes) Write(p []byte) (int, error) {
	n, err := w.Writer.Write(p)
	if err != nil {
		err = errWriting
	}
	return n, err
}

// reads stops when nobody wants it any more.
type reads struct {
	io.Reader
	ctx context.Context
}

func (r reads) Read(p []byte) (int, error) {
	if r.ctx != nil && r.ctx.Err() != nil {
		return 0, r.ctx.Err()
	}
	return r.Reader.Read(p)
}

func copyTo(to, from string, most int64, ctx context.Context) (int64, error) {
	src, err := os.Open(from)
	if err != nil {
		return 0, err
	}
	defer src.Close()
	dst, err := os.OpenFile(to, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0644)
	if err != nil {
		return 0, errWriting
	}
	n, err := io.Copy(writes{dst}, reads{io.LimitReader(src, most), ctx})
	if dst.Close() != nil && err == nil {
		err = errWriting
	}
	return n, err
}

func weight(ctx context.Context, folder string) (total int64) {
	filepath.WalkDir(folder, func(_ string, f fs.DirEntry, err error) error {
		if err != nil || !f.Type().IsRegular() {
			return ctx.Err()
		}
		if info, err := f.Info(); err == nil {
			total += info.Size()
		}
		if total > largestFolder {
			return fs.SkipAll
		}
		return ctx.Err()
	})
	return
}

// compress writes a zip with the folder in it. A link stays a link, so nothing
// from outside the folder comes along. What can't be read is an error, because
// a folder with something missing looks whole.
func compress(ctx context.Context, to, folder, name string) (int64, error) {
	dst, err := os.OpenFile(to, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0644)
	if err != nil {
		return 0, errWriting
	}
	defer dst.Close()
	z := zip.NewWriter(writes{dst})
	err = filepath.WalkDir(folder, func(path string, f fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		info, err := f.Info()
		if err != nil {
			return err
		}
		if !info.IsDir() && !info.Mode().IsRegular() && info.Mode()&fs.ModeSymlink == 0 {
			return nil // a socket or a pipe holds nothing
		}
		header, err := zip.FileInfoHeader(info)
		if err != nil {
			return err
		}
		inside, err := filepath.Rel(folder, path)
		if err != nil {
			return err
		}
		header.Name = filepath.ToSlash(filepath.Join(name, inside))
		if info.IsDir() {
			header.Name += "/"
		} else {
			header.Method = zip.Deflate
		}
		w, err := z.CreateHeader(header)
		if err != nil || info.IsDir() {
			return err
		}
		if info.Mode()&fs.ModeSymlink != 0 {
			leads, err := os.Readlink(path)
			if err == nil {
				_, err = io.WriteString(w, leads)
			}
			return err
		}
		src, err := os.Open(path)
		if err != nil {
			return err
		}
		defer src.Close()
		_, err = io.Copy(w, reads{src, ctx})
		return err
	})
	if err == nil {
		err = z.Close()
	}
	if err != nil {
		return 0, err
	}
	about, err := dst.Stat()
	if err != nil {
		return 0, errWriting
	}
	return about.Size(), nil
}

// LetGo is for files that were sent, taken out, or are still on their way in.
func (h *Hilltop) LetGo(ids []string) {
	for _, id := range ids {
		if !plainID.MatchString(id) {
			continue
		}
		h.mu.Lock()
		stop := h.taking[id]
		h.mu.Unlock()
		if stop != nil {
			stop() // it clears up after itself
			continue
		}
		os.RemoveAll(filepath.Join(room(), id))
		h.album.forget(id)
	}
}

// StillWaiting gives back the files that are here, ready to show, and clears
// away what no message box has. It is asked once, before anything is added.
func (h *Hilltop) StillWaiting(files []WaitingFile) []WaitingFile {
	out, have := []WaitingFile{}, []string{}
	for _, f := range files {
		if !plainID.MatchString(f.ID) {
			continue
		}
		f.findMarks()
		f.Path = filepath.Join(room(), f.ID, filepath.Base(f.Name))
		if about, err := os.Stat(f.Path); err != nil || !about.Mode().IsRegular() {
			continue
		}
		h.show(&f)
		out, have = append(out, f), append(have, f.ID)
	}
	left, _ := os.ReadDir(room())
	for _, f := range left {
		if plainID.MatchString(f.Name()) && !slices.Contains(have, f.Name()) {
			os.RemoveAll(filepath.Join(room(), f.Name()))
		}
	}
	os.RemoveAll(arriving())
	go clearOut()
	return out
}

// arriving is where a picture from the clipboard lands before it is taken in.
func arriving() string { return filepath.Join(filepath.Dir(outbox()), "arriving") }

// land writes a picture down that has no file of its own.
func land(png []byte) string {
	if len(png) == 0 || os.MkdirAll(arriving(), 0700) != nil {
		return ""
	}
	folder, err := os.MkdirTemp(arriving(), "")
	if err != nil {
		return ""
	}
	path := filepath.Join(folder, "Picture.png")
	if os.WriteFile(path, png, 0600) != nil {
		os.RemoveAll(folder)
		return ""
	}
	return path
}

// PastedFiles gives the files on the clipboard. If there are none, and pictures
// is set, a picture that is there comes as a file.
func (h *Hilltop) PastedFiles(pictures bool) []string { return pastedFiles(pictures) }

// Choose opens the file browser. Nothing chosen gives nothing.
func (h *Hilltop) Choose() []string {
	ask := h.app.Dialog.OpenFile().SetTitle("Attach Files").CanChooseFiles(true)
	if all := h.app.Window.GetAll(); len(all) > 0 {
		ask.AttachToWindow(all[0])
	}
	chosen, _ := ask.PromptForMultipleSelection()
	return chosen
}
