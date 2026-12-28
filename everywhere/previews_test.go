package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestOnlyPlayersArePlayed(t *testing.T) {
	h := &Hilltop{}
	for _, address := range []string{"", "javascript:alert(1)", "https://example.org/", "https://player.vimeo.com.example.org/video/1", "https://www.youtube-nocookie.com/redirect?q=x"} {
		if got := h.Player(address); got != "" {
			t.Errorf("%s is played at %s", address, got)
		}
	}
	at := h.Player(`https://player.vimeo.com/video/1?autoplay=1&dnt=1"><script>`)
	r := httptest.NewRequest("GET", at, nil)
	w := httptest.NewRecorder()
	serveStage(w, r)
	if w.Code != 200 || strings.Contains(w.Body.String(), "<script") || !strings.Contains(w.Body.String(), `src="https://player.vimeo.com/video/1?autoplay=1&amp;dnt=1`) {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
	r.Host = "elsewhere.example"
	w = httptest.NewRecorder()
	if serveStage(w, r); w.Code != 404 {
		t.Fatal("another site can use it")
	}
}
