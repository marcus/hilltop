package main

import (
	"archive/zip"
	"bytes"
	"image"
	"image/png"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

const id1, id2 = "00000000000000000000000000000001", "00000000000000000000000000000002"

func shelf(t *testing.T) (*Hilltop, string) {
	t.Setenv("HILLTOP_HOME", t.TempDir())
	t.Setenv("XDG_CACHE_HOME", t.TempDir())
	return &Hilltop{}, t.TempDir()
}

func write(t *testing.T, path string, b []byte) string {
	t.Helper()
	os.MkdirAll(filepath.Dir(path), 0755)
	if err := os.WriteFile(path, b, 0644); err != nil {
		t.Fatal(err)
	}
	return path
}

func pixels(w, h int) []byte {
	var b bytes.Buffer
	png.Encode(&b, image.NewRGBA(image.Rect(0, 0, w, h)))
	return b.Bytes()
}

func TestWhatWaitsIsACopyAndIsStillThereNextTime(t *testing.T) {
	h, from := shelf(t)
	path := write(t, filepath.Join(from, "corner.png"), pixels(80, 50))
	f := h.TakeIn(id1, path)
	if f.Problem != nil || f.Name != "corner.png" || f.Width != 80 || f.Height != 50 || f.URL == "" {
		t.Fatalf("%+v", f)
	}
	h.TakeIn(id2, path) // no message box has this one
	os.Remove(path)
	next := &Hilltop{}
	again := next.StillWaiting([]WaitingFile{f, {ID: "../../etc", Name: "passwd"}})
	if len(again) != 1 || again[0].Path != f.Path {
		t.Fatalf("%+v", again)
	}
	left, _ := os.ReadDir(room())
	if len(left) != 1 {
		t.Fatalf("leftovers stayed: %v", left)
	}
	next.LetGo([]string{id1, "../"})
	if left, _ := os.ReadDir(room()); len(left) != 0 {
		t.Fatalf("%v", left)
	}
}

func TestWhatCannotBeAdded(t *testing.T) {
	h, from := shelf(t)
	big := write(t, filepath.Join(from, "film.mov"), nil)
	os.Truncate(big, largestFile+1)
	for path, want := range map[string]string{
		big:                                "film.mov is 104.9 MB. Hilltop sends files up to 100 MB.",
		filepath.Join(from, "nothing.txt"): "Hilltop can’t read nothing.txt.",
	} {
		if f := h.TakeIn(id1, path); f.Problem == nil || f.Problem.Message != want {
			t.Errorf("%s: %+v", path, f.Problem)
		}
	}
	if left, _ := os.ReadDir(room()); len(left) != 0 {
		t.Fatalf("something is left of what was refused: %v", left)
	}
}

func TestAFolderIsCompressed(t *testing.T) {
	h, from := shelf(t)
	write(t, filepath.Join(from, "secret.txt"), []byte("outside"))
	write(t, filepath.Join(from, "Textures/road/asphalt.txt"), []byte("grey"))
	write(t, filepath.Join(from, "Textures/.hidden"), []byte("x"))
	linked := os.Symlink("../secret.txt", filepath.Join(from, "Textures/link")) == nil
	f := h.TakeIn(id1, filepath.Join(from, "Textures"))
	if f.Problem != nil || f.Name != "Textures.zip" {
		t.Fatalf("%+v", f)
	}
	z, err := zip.OpenReader(f.Path)
	if err != nil {
		t.Fatal(err)
	}
	defer z.Close()
	names := []string{}
	for _, e := range z.File {
		names = append(names, e.Name)
	}
	for _, want := range []string{"Textures/", "Textures/road/asphalt.txt", "Textures/.hidden"} {
		if !slices.Contains(names, want) {
			t.Errorf("%s isn't in %v", want, names)
		}
	}
	if b, _ := os.ReadFile(f.Path); linked && bytes.Contains(b, []byte("outside")) {
		t.Error("a link brought along what it leads to")
	}
}

// The page is given pictures and nothing else, whatever it asks for.
func TestOnlyFreshPicturesAreServed(t *testing.T) {
	h, from := shelf(t)
	h.TakeIn(id1, write(t, filepath.Join(from, "corner.png"), append(pixels(2000, 10), "a note at the end"...)))
	h.album.add(&h.album.kept, "page-small", write(t, filepath.Join(from, "page.html"), []byte("<script>")))
	serve := h.album.serve(http.NotFoundHandler())
	get := func(path string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		serve.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		return w
	}
	w := get("/picture/" + id1)
	if w.Code != 200 || w.Header().Get("Content-Type") != "image/png" || strings.Contains(w.Body.String(), "a note") {
		t.Errorf("%d %v", w.Code, w.Header())
	}
	for _, path := range []string{"/picture/page-small", "/picture/" + id2, "/picture/../" + id1, "/picture//etc/passwd"} {
		if w := get(path); w.Code != 404 {
			t.Errorf("%s: %d", path, w.Code)
		}
	}
}

func TestSigningOutLeavesNoFilesBehind(t *testing.T) {
	h, from := shelf(t)
	path := write(t, filepath.Join(from, "corner.png"), pixels(80, 50))
	f := h.TakeIn(id1, path)
	turn := h.turn.Load()
	if _, err := h.handOut(path, turn); err != nil {
		t.Fatal(err)
	}
	seen := h.album.add(&h.album.kept, "sent-small", path)
	land(pixels(4, 4))
	// One that is still on its way in. It's too large to be done by then.
	big := filepath.Join(from, "big.bin")
	write(t, big, nil)
	os.Truncate(big, 90<<20)
	late := make(chan WaitingFile)
	go func() { late <- h.TakeIn(id2, big) }()
	for on := false; !on; {
		h.mu.Lock()
		on = h.taking[id2] != nil
		h.mu.Unlock()
	}

	h.ForgetFiles()
	if f := <-late; f.Problem == nil {
		t.Error("a file came in after signing out")
	}
	if _, err := h.handOut(path, turn); err == nil {
		t.Error("a file asked for before signing out was handed out after it")
	}
	for _, dir := range []string{room(), outbox(), arriving()} {
		if left, _ := os.ReadDir(dir); len(left) != 0 {
			t.Errorf("%s still has %v", dir, left)
		}
	}
	for _, url := range []string{f.URL, seen} {
		if h.album.find(strings.TrimPrefix(url, albumPath)) != nil {
			t.Errorf("%s can still be drawn", url)
		}
	}
	if _, err := os.Stat(path); err != nil {
		t.Error("the original went too")
	}
}
