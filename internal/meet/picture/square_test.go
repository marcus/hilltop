package picture

import (
	"bytes"
	"image"
	"image/color"
	"testing"
)

// A profile picture is the middle of the photo, upright and small, without
// anything the camera wrote beside it.
func TestSquare(t *testing.T) {
	m := image.NewNRGBA(image.Rect(0, 0, 1600, 800))
	for y := range 800 {
		for x := range 1600 {
			c := color.NRGBA{200, 30, 30, 255} // the sides, which go
			if x >= 400 && x < 1200 {
				if c = (color.NRGBA{30, 30, 200, 255}); x < 800 {
					c = color.NRGBA{30, 200, 30, 255}
				}
			}
			m.Set(x, y, c)
		}
	}
	photo := withNotes(asJPEG(m), exif(6))
	got, err := Square(photo)
	if err != nil || got.Width != SquareSide || got.Height != SquareSide {
		t.Fatal(got.Width, got.Height, err)
	}
	if bytes.Contains(got.Data, []byte("Exif")) {
		t.Error("the camera's notes went along")
	}
	// Turned a quarter to the right, what was on the left is at the top.
	im := decode(t, got)
	if !near(im.At(256, 60), color.NRGBA{30, 200, 30, 255}, 12) || !near(im.At(256, 450), color.NRGBA{30, 30, 200, 255}, 12) {
		t.Error(im.At(256, 60), im.At(256, 450))
	}
	clear, err := Square(asPNG(image.NewNRGBA(image.Rect(0, 0, 40, 60))))
	if err != nil || clear.Width != 40 || !near(decode(t, clear).At(20, 20), color.White, 2) {
		t.Error("a small clear one is enlarged, or not on white", clear.Width, err)
	}
}
