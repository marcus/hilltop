package main

import (
	"encoding/json"
	"html"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"

	command "github.com/marcus/hilltop/internal/meet/embed"
)

// Preview is what would go with a message that says text. Its picture can be
// drawn from then on, in the message box and in the message.
func (h *Hilltop) Preview(text string, typing bool) json.RawMessage {
	args := []string{"--json", "preview", "-"}
	if typing {
		args = append(args, "--typing")
	}
	turn := h.turn.Load()
	out := command.Run(args, text)
	var got struct {
		Preview struct{ Picture struct{ ID, Path string } }
	}
	if json.Unmarshal(out, &got) == nil && got.Preview.Picture.Path != "" && turn == h.turn.Load() {
		h.album.add(&h.album.kept, got.Preview.Picture.ID+"-small", got.Preview.Picture.Path)
	}
	return answer(out)
}

// The players a card can hold. The command makes these addresses.
var players = []string{"https://www.youtube-nocookie.com/embed/", "https://player.vimeo.com/video/"}

// stage is a page around a site's player. YouTube plays only on a page that
// says where it is, and on Linux the screens have an address of their own kind,
// which the browser never tells. So the page around it comes from this computer.
// It holds nothing, and can't reach Hilltop.
type stage struct {
	once sync.Once
	at   string
}

// Player gives the address of the page that plays an address, or nothing.
func (h *Hilltop) Player(address string) string {
	if !plays(address) {
		return ""
	}
	h.stage.once.Do(func() {
		l, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			return
		}
		h.stage.at = "http://" + l.Addr().String() + "/?"
		go http.Serve(l, http.HandlerFunc(serveStage))
	})
	if h.stage.at == "" {
		return ""
	}
	return h.stage.at + url.QueryEscape(address)
}

func plays(address string) bool {
	for _, p := range players {
		if strings.HasPrefix(address, p) {
			return true
		}
	}
	return false
}

func serveStage(w http.ResponseWriter, r *http.Request) {
	address, err := url.QueryUnescape(r.URL.RawQuery)
	if err != nil || r.URL.Path != "/" || !plays(address) || !strings.HasPrefix(r.Host, "127.0.0.1:") {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; frame-src https://www.youtube-nocookie.com https://player.vimeo.com")
	w.Header().Set("Referrer-Policy", "origin")
	w.Header().Set("Cache-Control", "no-store")
	w.Write([]byte(`<!doctype html><style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe{border:0;width:100%;height:100%;display:block}</style>
<iframe src="` + html.EscapeString(address) + `" allow="autoplay; fullscreen; encrypted-media; picture-in-picture" allowfullscreen></iframe>`))
}
