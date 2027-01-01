package shared

import (
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/meet/client"
)

const clipPath = "/clip/"

// Clip is for the two asset handlers. The page gets only a temporary URL.
type Clip struct{ Path, Type string }

func (h *Client) Movie(chat, message, file string) Seen {
	turn := h.turn.Load()
	var got []client.File
	if p := h.follow(&got, "fetch", chat, message, file); p != nil {
		return Seen{Outcome: Outcome{p}}
	}
	a := &h.album
	a.mu.Lock()
	defer a.mu.Unlock()
	if turn != h.turn.Load() || len(got) != 1 || got[0].ID != file || !got[0].Video || got[0].Path == "" {
		return Seen{Outcome: Outcome{unfinished()}}
	}
	f := got[0]
	kind := f.Type
	if !strings.HasPrefix(kind, "video/") {
		kind = "video/mp4"
		switch strings.ToLower(filepath.Ext(f.Name)) {
		case ".webm":
			kind = "video/webm"
		case ".mov":
			kind = "video/quicktime"
		}
	}
	if a.clips == nil {
		a.clips = make(map[string]Clip)
	}
	url := clipPath + rand.Text()
	a.clips[url] = Clip{f.Path, kind}
	return Seen{URL: url}
}

func (h *Client) CloseMovie(url string) {
	h.album.mu.Lock()
	defer h.album.mu.Unlock()
	delete(h.album.clips, url)
}

func Video(h *Client, url string) Clip { return h.album.clip(url) }

func (a *album) clip(url string) Clip {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.clips[url]
}

func (c Clip) serve(w http.ResponseWriter, r *http.Request) {
	src, err := os.Open(c.Path)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer src.Close()
	w.Header().Set("Content-Type", c.Type)
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
	w.Header().Set("Cache-Control", "no-store")
	// WebView2 requests from the playhead to the end. Wails buffers each
	// response on Windows, so answer in pieces, even for the first seek.
	if runtime.GOOS == "windows" {
		start, end, _ := strings.Cut(strings.TrimPrefix(r.Header.Get("Range"), "bytes="), "-")
		first, err := strconv.ParseInt(start, 10, 64)
		last, _ := strconv.ParseInt(end, 10, 64)
		if err == nil && (end == "" || last-first >= 4<<20) {
			r.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", first, first+(4<<20)-1))
		}
	}
	http.ServeContent(w, r, "", time.Time{}, src)
}

// TakeFrame takes the canvas PNG through the same waiting room as a photograph.
func (h *Client) TakeFrame(id, png string) WaitingFile {
	src := base64.NewDecoder(base64.StdEncoding, strings.NewReader(png))
	return TakeStream(h, id, "Frame.png", src)
}
