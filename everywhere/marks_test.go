package main

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	"image/draw"
	"image/gif"
	"image/jpeg"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/picture"
)

// secret is green, with a red patch from 100, 80 to 220, 140 that must never be seen.
func secret() *image.RGBA {
	img := image.NewRGBA(image.Rect(0, 0, 400, 300))
	draw.Draw(img, img.Rect, image.NewUniform(color.RGBA{0, 153, 0, 255}), image.Point{}, draw.Src)
	draw.Draw(img, image.Rect(100, 80, 220, 140), image.NewUniform(color.RGBA{255, 0, 0, 255}), image.Point{}, draw.Src)
	return img
}

func file(t *testing.T, name string, img image.Image) []byte {
	t.Helper()
	var b bytes.Buffer
	var err error
	switch filepath.Ext(name) {
	case ".jpg":
		err = jpeg.Encode(&b, img, &jpeg.Options{Quality: 95})
	case ".gif":
		err = gif.Encode(&b, img, nil)
	default:
		err = png.Encode(&b, img)
	}
	if err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

func hiding(x, y, x2, y2 float64) string {
	return fmt.Sprintf(`{"marks":[{"id":"A","kind":"hide","color":"red","width":1,"unit":1,"points":[[%g,%g],[%g,%g]]}]}`, x, y, x2, y2)
}

// marked takes a picture in and draws marks into it.
func marked(t *testing.T, h *Hilltop, name string, b []byte, marks string, pieces ...Piece) WaitingFile {
	t.Helper()
	f := h.TakeIn(id1, write(t, filepath.Join(t.TempDir(), name), b))
	if out := h.KeepMarks(f, marks); out.Problem != nil {
		t.Fatal(out.Problem)
	}
	f.Marks = &Marks{Original: f.Name, Width: f.Width, Height: f.Height}
	f = h.DrawMarks(f, pieces)
	if f.Problem != nil {
		t.Fatal(f.Problem)
	}
	return f
}

func TestWhatIsHiddenIsGoneFromTheFile(t *testing.T) {
	for _, name := range []string{"a.png", "a.jpg"} {
		h, _ := shelf(t)
		// Between pixels, and with nothing at all from the screens.
		f := marked(t, h, name, file(t, name, secret()), hiding(219.6, 139.7, 100.4, 80.3))
		b, err := os.ReadFile(f.Path)
		if err != nil || f.Name != name || f.Width != 400 || f.Height != 300 || f.Size != int64(len(b)) {
			t.Fatalf("%+v %v", f, err)
		}
		img, _, err := image.Decode(bytes.NewReader(b))
		if err != nil {
			t.Fatal(err)
		}
		for y := range 300 {
			for x := range 400 {
				r, g, b, _ := img.At(x, y).RGBA()
				// A JPEG mixes neighbors, so its edges are only checked for red.
				if r>>8 > g>>8+40 {
					t.Fatalf("%s shows what was hidden at %d, %d", name, x, y)
				}
				if in := image.Pt(x, y).In(image.Rect(100, 80, 220, 140)); name == "a.png" && in != (r>>8 == 0x10 && g>>8 == 0x14 && b>>8 == 0x18) {
					t.Fatalf("not covered to the last pixel at %d, %d", x, y)
				}
			}
		}
	}
}

// Cameras keep a small copy inside a photo, with a place and a time. Only the
// time goes along.
func TestNothingElseComesAlong(t *testing.T) {
	img := secret()
	small := file(t, "small.jpg", img)
	photo, err := picture.Encode(img, true, "2026:12:19 09:50:00")
	if err != nil {
		t.Fatal(err)
	}
	// Notes such as a camera writes: a small copy, and words.
	note := append([]byte("Exif\x00\x00junk, GPS N 12.5, secret "), small...)
	seg := append([]byte{0xff, 0xed, byte((len(note) + 2) >> 8), byte(len(note) + 2)}, note...)
	photo = append(append(append([]byte{}, photo[:2]...), seg...), photo[2:]...)
	photo = append(photo, "secret at the end"...)
	if n := bytes.Count(photo, []byte{0xff, 0xd8, 0xff}); n != 2 {
		t.Fatalf("the photo came with %d pictures", n)
	}
	h, _ := shelf(t)
	f := marked(t, h, "IMG_1.jpg", photo, hiding(90, 70, 230, 150))
	b, _ := os.ReadFile(f.Path)
	if bytes.Count(b, []byte{0xff, 0xd8, 0xff}) != 1 || bytes.Contains(b, []byte("secret")) || bytes.Contains(b, []byte("GPS")) {
		t.Fatal("something else came along")
	}
	if at := picture.Taken(b); at != "2026:12:19 09:50:00" {
		t.Fatalf("taken %q", at)
	}
	if n := bytes.Count(b, []byte("Exif")); n != 1 {
		t.Fatalf("%d notes", n)
	}
	// A PNG keeps the time in a place of its own.
	b, err = picture.Encode(img, false, "2026:12:19 09:50:00")
	if _, e := png.Decode(bytes.NewReader(b)); err != nil || e != nil || picture.Taken(b) != "2026:12:19 09:50:00" {
		t.Fatal(err, e, picture.Taken(b))
	}
}

func TestCropAndMarksInTheFile(t *testing.T) {
	h, _ := shelf(t)
	ink := image.NewRGBA(image.Rect(0, 0, 10, 10))
	draw.Draw(ink, ink.Rect, image.NewUniform(color.RGBA{0, 0, 255, 255}), image.Point{}, draw.Src)
	f := marked(t, h, "a.gif", file(t, "a.gif", secret()), `{"crop":[[160,100],[90,50]],"marks":[]}`, Piece{X: 200, Y: 120, PNG: file(t, "ink.png", ink)})
	if f.Name != "a.png" || f.Width != 90 || f.Height != 50 {
		t.Fatalf("%+v", f)
	}
	b, _ := os.ReadFile(f.Path)
	img, _ := png.Decode(bytes.NewReader(b))
	at := func(x, y int) color.RGBA { return color.RGBAModel.Convert(img.At(x, y)).(color.RGBA) }
	if img.Bounds() != image.Rect(0, 0, 90, 50) || at(45, 25) != (color.RGBA{0, 0, 255, 255}) || at(5, 5).R < 240 || at(80, 45).G < 140 {
		t.Fatal(img.Bounds(), at(45, 25), at(5, 5), at(80, 45))
	}
	if _, err := os.Stat(filepath.Join(room(), id1, "a.gif")); err == nil {
		t.Fatal("the one without marks is still where the one that goes is")
	}
	// Stopped before the message box knew any of this.
	next := &Hilltop{}
	again := next.StillWaiting([]WaitingFile{{ID: id1, Name: "a.gif", Width: 400, Height: 300}})
	if len(again) != 1 || again[0].Name != "a.png" || again[0].Marks == nil || again[0].Marks.Drawn || again[0].Marks.Original != "a.gif" || again[0].Marks.Width != 400 {
		t.Fatalf("%+v", again)
	}
	plain := next.RemoveMarks(again[0])
	if plain.Problem != nil || plain.Name != "a.gif" || plain.Width != 400 || plain.Marks != nil {
		t.Fatalf("%+v", plain)
	}
	left, _ := os.ReadDir(filepath.Join(room(), id1))
	if len(left) != 1 || left[0].Name() != "a.gif" {
		t.Fatal(left)
	}
}

func TestMarksItCannotReadAreLeftAlone(t *testing.T) {
	h, _ := shelf(t)
	f := marked(t, h, "a.png", file(t, "a.png", secret()), hiding(100, 80, 220, 140))
	path := filepath.Join(room(), id1, marksName)
	newer := []byte(strings.Replace(hiding(100, 80, 220, 140), "hide", "blur", 1))
	write(t, path, newer)
	if c := h.MarkUp(f); c.Problem == nil {
		t.Fatal("opened as if there were none")
	}
	if d := h.DrawMarks(f, nil); d.Problem == nil {
		t.Fatal("drawn without one of them")
	}
	if b, _ := os.ReadFile(path); !bytes.Equal(b, newer) {
		t.Fatal("changed")
	}
	if d := h.RemoveMarks(f); d.Problem != nil {
		t.Fatal(d.Problem)
	}
}

// The first mark is written down with the picture at once, so stopping can't
// leave it looking plain. A folder that has gone isn't made again.
func TestStoppingAfterTheFirstMark(t *testing.T) {
	h, _ := shelf(t)
	f := h.TakeIn(id1, write(t, filepath.Join(t.TempDir(), "a.png"), file(t, "a.png", secret())))
	if out := h.KeepMarks(f, hiding(100, 80, 220, 140)); out.Problem != nil {
		t.Fatal(out.Problem)
	}
	again := (&Hilltop{}).StillWaiting([]WaitingFile{f})
	if len(again) != 1 || again[0].Marks == nil || again[0].Marks.Drawn {
		t.Fatalf("%+v", again)
	}
	// The box knew the marks, and not the last of them.
	f = again[0]
	f.Marks.Drawn = true
	if again = (&Hilltop{}).StillWaiting([]WaitingFile{f}); again[0].Marks.Drawn {
		t.Fatal("taken as finished")
	}
	h.ForgetFiles()
	if out := h.KeepMarks(f, hiding(100, 80, 220, 140)); out.Problem == nil {
		t.Fatal("written after signing out")
	}
	if _, err := os.Stat(room()); err == nil {
		t.Fatal("the folder is back")
	}
}
