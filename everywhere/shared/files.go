package shared

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"image"
	"image/png"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	command "github.com/marcus/hilltop/internal/meet/embed"
	"github.com/marcus/hilltop/internal/meet/picture"
)

// Client owns the waiting room and the album for one running app.
// The shell supplies the parts that talk to other apps.
type Client struct {
	Emit      func(string, any)
	Downloads func() string
	OpenPath  func(string) error
	CopyPath  func(string, []byte) bool
	DragOut   func(string, string, func() string)
	Active    func() context.Context

	mu      sync.Mutex
	album   album
	taking  map[string]context.CancelFunc
	turn    atomic.Int64 // changes on sign out
	handing sync.Mutex
	marking sync.Mutex
}

func Pictures(h *Client, rest http.Handler) http.Handler { return h.album.serve(rest) }
func Image(h *Client, id string) []byte                  { return h.album.find(id) }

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

// album holds pictures and any video open in the player. Each picture is a
// fresh copy: made by the command from what someone sent, or here from
// something waiting in a message box.
type album struct {
	mu      sync.Mutex
	kept    map[string]string // drawn by the command, by where it is
	waiting map[string]string // somebody's own file, drawn when it is first asked for
	drawn   map[string][]byte
	clips   map[string]Clip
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
	delete(a.drawn, id+toDrawOn)
}

func (a *album) clear() {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.kept, a.waiting, a.drawn, a.clips = nil, nil, nil, nil
}

var plainFace = regexp.MustCompile(`^face-([0-9a-f]{64})$`)

// find gives a picture's copy. One that somebody has as their icon is named by
// the file the command made of it.
func (a *album) find(id string) []byte {
	if face := plainFace.FindStringSubmatch(id); face != nil {
		b, _ := os.ReadFile(filepath.Join(profile(), "pictures", face[1]+".jpg"))
		return b
	}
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
		a.keep(id, c.Data)
	}
	return c.Data
}

// keep needs the lock.
func (a *album) keep(id string, data []byte) {
	if a.drawn == nil {
		a.drawn = map[string][]byte{}
	}
	a.drawn[id] = data
}

// serve answers for pictures and open clips, and leaves the rest to the screens.
func (a *album) serve(rest http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, clipPath) {
			a.clip(r.URL.Path).serve(w, r)
			return
		}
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
func (h *Client) follow(out any, args ...string) *Problem {
	var last []byte
	ended := make(chan struct{})
	listener := command.Listen(append(append([]string{"--json"}, args...), "--progress"), func(line []byte) {
		var step struct {
			Progress json.RawMessage `json:"progress"`
		}
		if json.Unmarshal(line, &step) == nil && step.Progress != nil {
			h.Emit("coming", step.Progress)
			return
		}
		last = bytes.Clone(line)
	}, func() { close(ended) })
	if h.Active != nil {
		defer context.AfterFunc(h.Active(), listener.Stop)()
	}
	<-ended
	return read(last, out)
}

func read(line []byte, out any) *Problem {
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
func (h *Client) Picture(chat, message, file string, large bool) Seen {
	size := "small"
	if large {
		size = "large"
	}
	turn := h.turn.Load()
	p, c := h.fresh(chat, message, file, size)
	if p == nil && turn != h.turn.Load() {
		p = unfinished()
	}
	if p != nil {
		return Seen{Outcome: Outcome{p}}
	}
	return Seen{URL: h.album.add(&h.album.kept, file+"-"+size, c.Path), Width: c.Width, Height: c.Height}
}

type freshCopy struct {
	Path          string
	Width, Height int
}

func (h *Client) fresh(chat, message, file, size string) (*Problem, freshCopy) {
	var c freshCopy
	p := h.follow(&c, "fetch", chat, message, file, "--preview", size)
	return p, c
}

// original is the file itself, fetched if it isn't here.
func (h *Client) original(chat, message, file string, more ...string) (string, *Problem) {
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
func (h *Client) SaveFile(chat, message, file string) Outcome {
	to := h.Downloads()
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
func (h *Client) OpenFile(chat, message, file string) Outcome {
	out, p := Export(h, chat, message, file)
	if p != nil {
		return Outcome{p}
	}
	if slices.Contains(programs, strings.ToLower(filepath.Ext(out))) {
		out = filepath.Dir(out)
	}
	if h.OpenPath(out) != nil {
		return Outcome{&Problem{"not_opened", "Nothing here opens this file. Save it to Downloads instead."}}
	}
	return Outcome{}
}

// Export gives the shell a copy it may share with another app.
func Export(h *Client, chat, message, file string) (string, *Problem) {
	turn := h.turn.Load()
	path, p := h.original(chat, message, file)
	if p != nil {
		return "", p
	}
	out, err := h.handOut(path, turn)
	if err != nil {
		return "", unfinished()
	}
	return out, nil
}

// CopyFile puts a file on the clipboard, to paste into a folder. A picture can
// also be pasted into a document.
func (h *Client) CopyFile(chat, message, file string, isPicture bool) Outcome {
	turn := h.turn.Load()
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
	out, err := h.handOut(path, turn)
	if err != nil || !h.CopyPath(out, pixels) {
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

// Drag is called when the pointer leaves with a file, to a folder or another app.
func (h *Client) Drag(chat, message, file, name string, isPicture bool) {
	small, turn := "", h.turn.Load()
	if isPicture {
		h.album.mu.Lock()
		small = h.album.kept[file+"-small"]
		h.album.mu.Unlock()
	}
	h.DragOut(name, small, func() string {
		path, p := h.original(chat, message, file)
		if p != nil {
			return ""
		}
		out, _ := h.handOut(path, turn)
		return out
	})
}

// Outbox is where copies go that other apps open, paste or take by dragging.
// The one Hilltop keeps stays as it arrived.
func Outbox() string {
	cache, err := os.UserCacheDir()
	if err != nil {
		cache = os.TempDir()
	}
	if runtime.GOOS == "android" {
		return filepath.Join(cache, "handoff", "files")
	}
	name := "hilltop"
	if os.Getenv("HILLTOP_HOME") != "" {
		name = Instance() // signing out of a test never touches somebody's own
	}
	return filepath.Join(cache, name, "files")
}

// ForgetFiles is for signing out. What waits in the message boxes, every
// picture and every copy handed out goes, and so does what is still on its way.
// What someone saved to Downloads is theirs.
func (h *Client) ForgetFiles() {
	h.turn.Add(1)
	h.mu.Lock()
	for _, stop := range h.taking {
		stop()
	}
	os.RemoveAll(room())
	h.album.clear()
	h.mu.Unlock()
	h.handing.Lock()
	defer h.handing.Unlock()
	os.RemoveAll(Outbox())
	os.RemoveAll(arriving())
}

// Where Windows keeps that a file came from the internet.
const fromElsewhere = ":Zone.Identifier"

// handOut makes a copy, unless someone has signed out since the turn it was asked in.
func (h *Client) handOut(path string, turn int64) (string, error) {
	return h.handOver(filepath.Base(path), turn, func(to string) error {
		_, err := copyTo(to, path, nil)
		if mark, e := os.ReadFile(path + fromElsewhere); runtime.GOOS == "windows" && e == nil {
			os.WriteFile(to+fromElsewhere, mark, 0600)
		}
		return err
	})
}

func (h *Client) handOver(name string, turn int64, write func(to string) error) (string, error) {
	h.handing.Lock()
	defer h.handing.Unlock()
	if turn != h.turn.Load() {
		return "", errors.New("signed out")
	}
	if err := os.MkdirAll(Outbox(), 0700); err != nil {
		return "", err
	}
	folder, err := os.MkdirTemp(Outbox(), "")
	if err != nil {
		return "", err
	}
	to := filepath.Join(folder, name)
	if err := write(to); err != nil {
		os.RemoveAll(folder)
		return "", err
	}
	return to, nil
}

// clearOut takes away the copies handed out before yesterday.
func clearOut() {
	old, _ := os.ReadDir(Outbox())
	for _, f := range old {
		if info, err := f.Info(); err == nil && time.Since(info.ModTime()) > 24*time.Hour {
			os.RemoveAll(filepath.Join(Outbox(), f.Name()))
		}
	}
}
