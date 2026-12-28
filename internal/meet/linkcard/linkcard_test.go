package linkcard

import (
	"bytes"
	"context"
	"image"
	"image/color"
	"image/png"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/picture"
)

func TestOnlyThePublicInternet(t *testing.T) {
	for _, s := range strings.Fields(`127.0.0.1 10.1.2.3 192.168.1.1 172.16.0.1 169.254.169.254 100.64.0.1 100.127.255.254 0.0.0.0 255.255.255.255 224.0.0.1 198.18.0.1
		::1 :: fe80::1 fc00::1 fd7a:115c:a1e0::1 ff02::1 ::ffff:127.0.0.1 ::ffff:100.100.1.1 64:ff9b::7f00:1 64:ff9b::c0a8:101 2002:7f00:1::1 2001:db8::1 2001::1`) {
		if public(netip.MustParseAddr(s)) {
			t.Errorf("%s is reachable", s)
		}
	}
	for _, s := range strings.Fields(`1.1.1.1 100.63.0.1 100.128.0.1 2606:4700:4700::1111 64:ff9b::101:101`) {
		if !public(netip.MustParseAddr(s)) {
			t.Errorf("%s is not reachable", s)
		}
	}
}

func TestAddressesNobodyLooksAt(t *testing.T) {
	for _, s := range []string{"https://hilltop.example.org/join#c2VjcmV0", "https://hilltop.example.org/join/#c2VjcmV0", "https://hilltop.example.org/pair#c2VjcmV0", "https://robin:pass@kart.club/",
		"http://localhost/", "http://printer/", "https://nas.local/", "http://192.168.1.1/", "http://[::1]/", "http://100.100.100.100/", "ftp://example.org/a", "https://ex\u0430mple.org/", "https:///a", "https://example.org/a", "https://www.example.com/"} {
		if u, err := url.Parse(s); err == nil && Allowed(u) {
			t.Errorf("%s is allowed", s)
		}
	}
	for _, s := range []string{"https://kart.club/join", "https://kart.club/a#join", "http://kart.club:8080/"} {
		if u, _ := url.Parse(s); !Allowed(u) {
			t.Errorf("%s is refused", s)
		}
	}
}

func here(t *testing.T) {
	reachable = func(a netip.Addr) bool { return a == netip.MustParseAddr("127.0.0.1") }
	t.Cleanup(func() { reachable = public })
}

func TestMake(t *testing.T) {
	here(t)
	im := image.NewRGBA(image.Rect(0, 0, 1200, 2400))
	for i := range im.Pix {
		im.Pix[i] = uint8(i * i >> 7)
	}
	im.Set(0, 0, color.Transparent)
	var large bytes.Buffer
	png.Encode(&large, im)
	var asked []*http.Request
	mux := http.NewServeMux()
	mux.HandleFunc("/page", func(w http.ResponseWriter, r *http.Request) {
		http.SetCookie(w, &http.Cookie{Name: "who", Value: "robin"})
		http.Redirect(w, r, "/kart?a=1#part", http.StatusFound)
	})
	mux.HandleFunc("/kart", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=iso-8859-1")
		w.Write([]byte("<head><!-- <meta property='og:title' content='Old'> --><title>Tab</title><script>'<meta property=\"og:title\" content=\"No\">'</script>" +
			"<meta content=\"Caf\xe9 &amp; > kart\" property=og:title><META name=\"description\" content='It drifts'>" +
			"<meta property='og:image' content='pic.png'><meta property='og:video' content='https://127.0.0.1/a.mp4'><meta property='og:video:type' content='video/mp4'>"))
	})
	mux.HandleFunc("/pic.png", func(w http.ResponseWriter, r *http.Request) { w.Write(large.Bytes()) })
	mux.HandleFunc("/inside", func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "http://192.168.1.1/", http.StatusFound)
	})
	mux.HandleFunc("/link", func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/join#c2VjcmV0", http.StatusFound) })
	mux.HandleFunc("/slow.html", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html")
		w.Write([]byte("<title>Words</title><meta property=og:image content=/late.png>"))
	})
	mux.HandleFunc("/late.png", func(w http.ResponseWriter, r *http.Request) { <-r.Context().Done() })
	mux.HandleFunc("/notes.txt", func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("notes")) })
	site := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { asked = append(asked, r); mux.ServeHTTP(w, r) }))
	defer site.Close()

	c, err := Make(t.Context(), site.URL+"/page#mine")
	if err != nil || c.Title != "Café & > kart" || c.Text != "It drifts" || c.Video != "https://127.0.0.1/a.mp4" {
		t.Fatalf("%+v %v", c, err)
	}
	if info, err := picture.Look(c.Picture); err != nil || info.Type != "image/jpeg" || info.Height < info.Width || len(c.Picture) > picture.CardBytes || c.Width != info.Width {
		t.Fatalf("%+v %v, %d bytes", info, err, len(c.Picture))
	}
	for _, r := range asked {
		if r.Header.Get("Cookie") != "" || r.Header.Get("Referer") != "" || strings.Contains(r.RequestURI, "mine") {
			t.Errorf("%s said %v", r.RequestURI, r.Header)
		}
	}
	for _, at := range []string{"/inside", "/link", "/notes.txt", "/nothing"} {
		if c, err := Make(t.Context(), site.URL+at); err == nil {
			t.Errorf("%s gave %+v", at, c)
		}
	}
	ctx, cancel := context.WithTimeout(t.Context(), 300*time.Millisecond)
	defer cancel()
	if c, err := Make(ctx, site.URL+"/slow.html"); err != nil || c.Title != "Words" || c.Picture != nil {
		t.Fatalf("%+v %v", c, err)
	}
}

func TestPlayer(t *testing.T) {
	for in, want := range map[string]string{
		"https://www.youtube.com/watch?v=jNQXAC9IVRw&t=1m5s":  "https://www.youtube-nocookie.com/embed/jNQXAC9IVRw?autoplay=1&playsinline=1&rel=0&start=65",
		"https://youtu.be/jNQXAC9IVRw?si=abc":                 "https://www.youtube-nocookie.com/embed/jNQXAC9IVRw?autoplay=1&playsinline=1&rel=0",
		"https://m.youtube.com/shorts/jNQXAC9IVRw":            "https://www.youtube-nocookie.com/embed/jNQXAC9IVRw?autoplay=1&playsinline=1&rel=0",
		"https://vimeo.com/76979871/abcdef1234":               "https://player.vimeo.com/video/76979871?autoplay=1&dnt=1&h=abcdef1234&playsinline=1",
		"https://www.youtube.com/@jawed":                      "",
		"https://youtube.com.example.org/watch?v=jNQXAC9IVRw": "",
		"https://www.youtube.com/watch?v=\"><script>":         "",
		"https://vimeo.com/blog":                              "",
	} {
		if got := Player(in); got != want {
			t.Errorf("%s gives %s", in, got)
		}
	}
}
