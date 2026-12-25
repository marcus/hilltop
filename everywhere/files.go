package main

import (
	"bytes"
	"encoding/json"
	"image"
	"image/png"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"

	command "github.com/marcus/hilltop/internal/meet/embed"
	"github.com/marcus/hilltop/internal/meet/picture"
)

// Problem is what to say when something didn't work. The same shape as the command's own.
type Problem struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

func (p *Problem) Error() string { return p.Message }

func unfinished() *Problem {
	return &Problem{"unreadable", "Hilltop couldn’t finish that. Try again."}
}

// Outcome is the answer to something that can fail.
type Outcome struct {
	Problem *Problem `json:"error,omitempty"`
}

// Seen is a picture the page may draw.
type Seen struct {
	URL    string `json:"url,omitempty"`
	Width  int    `json:"width,omitempty"`
	Height int    `json:"height,omitempty"`
	Outcome
}

// album holds the pictures the page may ask for, and nothing else. Each is a
// fresh copy: made by the command from what someone sent, or here from
// something waiting in a message box.
type album struct {
	mu      sync.Mutex
	kept    map[string]string // drawn by the command, by where it is
	waiting map[string]string // somebody's own file, drawn when it is first asked for
	drawn   map[string][]byte
}

const albumPath = "/picture/"

func (a *album) add(to *map[string]string, id, path string) string {
	a.mu.Lock()
	defer a.mu.Unlock()
	if *to == nil {
		*to = map[string]string{}
	}
	(*to)[id] = path
	return albumPath + id
}

func (a *album) forget(id string) {
	a.mu.Lock()
	defer a.mu.Unlock()
	delete(a.waiting, id)
	delete(a.drawn, id)
}

// find gives a picture's copy.
func (a *album) find(id string) []byte {
	a.mu.Lock()
	kept, waiting, drawn := a.kept[id], a.waiting[id], a.drawn[id]
	a.mu.Unlock()
	if kept != "" {
		b, _ := os.ReadFile(kept)
		return b
	}
	if drawn != nil || waiting == "" {
		return drawn
	}
	b, err := os.ReadFile(waiting)
	if err != nil {
		return nil
	}
	c, err := picture.Render(b, false)
	if err != nil {
		return nil
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.waiting[id] == waiting {
		if a.drawn == nil {
			a.drawn = map[string][]byte{}
		}
		a.drawn[id] = c.Data
	}
	return c.Data
}

// serve answers for pictures and leaves the rest to the screens.
func (a *album) serve(rest http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id, ok := strings.CutPrefix(r.URL.Path, albumPath)
		if !ok {
			rest.ServeHTTP(w, r)
			return
		}
		data := a.find(id)
		// Whatever it was, only these two are ever drawn.
		kind := picture.Type(data)
		if kind != "image/png" && kind != "image/jpeg" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", kind)
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Cache-Control", "max-age=31536000, immutable")
		w.Write(data)
	})
}

// follow runs a command that says how far it is, passes that on, and gives its answer.
func (h *Hilltop) follow(out any, args ...string) *Problem {
	var last []byte
	ended := make(chan struct{})
	command.Listen(append(append([]string{"--json"}, args...), "--progress"), func(line []byte) {
		var step struct {
			Progress json.RawMessage `json:"progress"`
		}
		if json.Unmarshal(line, &step) == nil && step.Progress != nil {
			h.send("coming", step.Progress)
			return
		}
		last = bytes.Clone(line)
	}, func() { close(ended) })
	<-ended
	return answer(last, out)
}

func answer(line []byte, out any) *Problem {
	var failed struct {
		Error *Problem `json:"error"`
	}
	if json.Unmarshal(line, &failed) == nil && failed.Error != nil {
		return failed.Error
	}
	if json.Unmarshal(line, out) != nil {
		return unfinished()
	}
	return nil
}

// Picture gets a picture somebody sent and gives a copy that is safe to draw: a
// small one for the chat, or a large one to look at closely.
func (h *Hilltop) Picture(chat, message, file string, large bool) Seen {
	size := "small"
	if large {
		size = "large"
	}
	p, c := h.fresh(chat, message, file, size)
	if p != nil {
		return Seen{Outcome: Outcome{p}}
	}
	return Seen{URL: h.album.add(&h.album.kept, file+"-"+size, c.Path), Width: c.Width, Height: c.Height}
}

type freshCopy struct {
	Path          string
	Width, Height int
}

func (h *Hilltop) fresh(chat, message, file, size string) (*Problem, freshCopy) {
	var c freshCopy
	p := h.follow(&c, "fetch", chat, message, file, "--preview", size)
	return p, c
}

// original is the file itself, fetched if it isn't here.
func (h *Hilltop) original(chat, message, file string, more ...string) (string, *Problem) {
	var got []struct{ Path string }
	if p := h.follow(&got, append([]string{"fetch", chat, message, file}, more...)...); p != nil {
		return "", p
	}
	if len(got) == 0 || got[0].Path == "" {
		return "", unfinished()
	}
	return got[0].Path, nil
}

// SaveFile puts a copy in Downloads, never over anything.
func (h *Hilltop) SaveFile(chat, message, file string) Outcome {
	to := downloads()
	if err := os.MkdirAll(to, 0755); err != nil {
		return Outcome{&Problem{"no_folder", "Hilltop can’t write to " + filepath.Base(to) + "."}}
	}
	_, p := h.original(chat, message, file, "--to", to)
	return Outcome{p}
}

// A file with one of these endings is a program to some system. Opening it
// would run it, so its folder opens and shows it instead.
var programs = strings.Fields(`.desktop .appimage .run .bin .sh .bash .zsh .fish .csh .ps1 .bat .cmd .com .exe .msi .msix .appx .scr .pif .lnk .url
	.jar .jnlp .vbs .vbe .js .jse .wsf .wsh .hta .cpl .reg .application .gadget .flatpakref .flatpakrepo .snap .deb .rpm`)

// OpenFile opens a copy in whatever this computer uses for that kind of file.
func (h *Hilltop) OpenFile(chat, message, file string) Outcome {
	path, p := h.original(chat, message, file)
	if p != nil {
		return Outcome{p}
	}
	out, err := handOut(path)
	if err == nil {
		if slices.Contains(programs, strings.ToLower(filepath.Ext(out))) {
			out = filepath.Dir(out)
		}
		err = open(h, out)
	}
	if err != nil {
		return Outcome{&Problem{"not_opened", "Nothing here opens this file. Save it to Downloads instead."}}
	}
	return Outcome{}
}

// CopyFile puts a file on the clipboard, to paste into a folder. A picture can
// also be pasted into a document.
func (h *Hilltop) CopyFile(chat, message, file string, isPicture bool) Outcome {
	path, p := h.original(chat, message, file)
	if p != nil {
		return Outcome{p}
	}
	var pixels []byte
	if isPicture {
		if p, fresh := h.fresh(chat, message, file, "large"); p == nil {
			pixels = asPNG(fresh.Path)
		}
	}
	out, err := handOut(path)
	if err != nil || !copyFile(out, pixels) {
		return Outcome{unfinished()}
	}
	return Outcome{}
}

// asPNG reads one of our own copies, never what somebody sent.
func asPNG(path string) []byte {
	b, err := os.ReadFile(path)
	if err != nil || picture.Type(b) == "image/png" {
		return b
	}
	im, _, err := image.Decode(bytes.NewReader(b))
	if err != nil {
		return nil
	}
	var out bytes.Buffer
	if (&png.Encoder{CompressionLevel: png.BestSpeed}).Encode(&out, im) != nil {
		return nil
	}
	return out.Bytes()
}

// Grip is called as the pointer goes down on a file, so that it can be dragged
// away. Let go of with an empty one.
func (h *Hilltop) Grip(chat, message, file, name string, isPicture bool) {
	if file == "" {
		grip("", "", nil)
		return
	}
	small := ""
	if isPicture {
		h.album.mu.Lock()
		small = h.album.kept[file+"-small"]
		h.album.mu.Unlock()
	}
	grip(name, small, func() string {
		path, p := h.original(chat, message, file)
		if p != nil {
			return ""
		}
		out, _ := handOut(path)
		return out
	})
}

// outbox is where copies go that other apps open, paste or take by dragging.
// The one Hilltop keeps stays as it arrived.
func outbox() string {
	cache, err := os.UserCacheDir()
	if err != nil {
		cache = os.TempDir()
	}
	return filepath.Join(cache, "hilltop", "files")
}

func handOut(path string) (string, error) {
	if err := os.MkdirAll(outbox(), 0700); err != nil {
		return "", err
	}
	folder, err := os.MkdirTemp(outbox(), "")
	if err != nil {
		return "", err
	}
	to := filepath.Join(folder, filepath.Base(path))
	if _, err := copyTo(to, path, 1<<62, nil); err != nil {
		os.RemoveAll(folder)
		return "", err
	}
	return to, nil
}

// clearOut takes away the copies handed out before yesterday.
func clearOut() {
	old, _ := os.ReadDir(outbox())
	for _, f := range old {
		if info, err := f.Info(); err == nil && time.Since(info.ModTime()) > 24*time.Hour {
			os.RemoveAll(filepath.Join(outbox(), f.Name()))
		}
	}
}
