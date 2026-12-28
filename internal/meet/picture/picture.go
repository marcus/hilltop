// Package picture reads pictures that other people sent.
//
// A hostile picture is the likeliest way into someone's computer, so an app
// never opens one itself. This package does, in Go, where a damaged file can
// only fail. It accepts four formats, refuses anything too large to be a
// picture before decoding it, and writes a fresh copy of the pixels at a size
// for the screen. The copy is what an app draws. Nothing from the original
// file, such as its color profile or its notes, is carried over.
package picture

import (
	"bytes"
	"errors"
	"image"
	"image/gif"
	"image/jpeg"
	"image/png"
	"io"
	"math"

	"golang.org/x/image/webp"
)

const (
	// MaxPixels is the most a picture may have. It covers a 48 megapixel
	// phone camera, and bounds the memory a small file can ask for.
	MaxPixels = 50_000_000
	maxSide   = 60_000
	// Stretch is how much longer than wide, or wider than long, a picture is
	// shown in a chat. Beyond that a small copy keeps its top or its middle.
	Stretch = 3
	// A small copy fits a chat on a sharp screen. A large one fills a screen.
	smallSide   = 1200
	largePixels = 12_000_000
	largeSide   = 16_000
	// A progressive JPEG is drawn in passes, each over the whole picture. Real
	// ones have about ten. A small file can ask for thousands.
	maxPasses = 100
)

var errNot = errors.New("not a picture this can show")

// Info is what a picture is, the right way up.
type Info struct {
	Type          string // image/png, image/jpeg, image/gif or image/webp
	Width, Height int
	turn          int // the EXIF orientation, 1 to 8
}

// Type recognizes a format by how the file starts, whatever its name says. It
// is empty for anything that is not one of the four.
func Type(start []byte) string {
	has := func(at int, s string) bool { return len(start) >= at+len(s) && string(start[at:at+len(s)]) == s }
	switch {
	case has(0, "\x89PNG\r\n\x1a\n"):
		return "image/png"
	case has(0, "\xff\xd8\xff"):
		return "image/jpeg"
	case has(0, "GIF87a"), has(0, "GIF89a"):
		return "image/gif"
	case has(0, "RIFF") && has(8, "WEBP"):
		return "image/webp"
	}
	return ""
}

// Look reads a picture's size without decoding it.
func Look(b []byte) (info Info, err error) {
	defer func() {
		if recover() != nil {
			info, err = Info{}, errNot
		}
	}()
	info.Type = Type(b)
	var c image.Config
	switch info.Type {
	case "image/png":
		c, err = png.DecodeConfig(bytes.NewReader(b))
	case "image/jpeg":
		c, err = jpeg.DecodeConfig(bytes.NewReader(b))
	case "image/gif":
		c, err = gif.DecodeConfig(bytes.NewReader(b))
	case "image/webp":
		c, err = webp.DecodeConfig(bytes.NewReader(b))
	default:
		err = errNot
	}
	if err != nil || !Fits(c.Width, c.Height) || info.Type == "image/jpeg" && passes(b) > maxPasses {
		return Info{}, errNot
	}
	info.Width, info.Height, info.turn = c.Width, c.Height, orientation(notes(b, info.Type, exifNote))
	if info.turn >= 5 {
		info.Width, info.Height = info.Height, info.Width
	}
	return info, nil
}

// LookReader reads a picture's size and orientation from a seekable stream
// without loading the whole file into memory.
func LookReader(rs io.ReadSeeker) (info Info, err error) {
	defer func() {
		if recover() != nil {
			info, err = Info{}, errNot
		}
	}()
	if _, err = rs.Seek(0, io.SeekStart); err != nil {
		return Info{}, errNot
	}
	var start [16]byte
	n, _ := io.ReadFull(rs, start[:])
	info.Type = Type(start[:n])
	if info.Type == "" {
		return Info{}, errNot
	}
	if _, err = rs.Seek(0, io.SeekStart); err != nil {
		return Info{}, errNot
	}
	var c image.Config
	switch info.Type {
	case "image/png":
		c, err = png.DecodeConfig(rs)
	case "image/jpeg":
		c, err = jpeg.DecodeConfig(rs)
	case "image/gif":
		c, err = gif.DecodeConfig(rs)
	case "image/webp":
		c, err = webp.DecodeConfig(rs)
	default:
		err = errNot
	}
	if err != nil || !Fits(c.Width, c.Height) {
		return Info{}, errNot
	}
	if info.Type == "image/jpeg" {
		if _, err = rs.Seek(0, io.SeekStart); err != nil || passesReader(rs) > maxPasses {
			return Info{}, errNot
		}
	}
	info.Width, info.Height, info.turn = c.Width, c.Height, orientation(exifReader(rs, info.Type))
	if info.turn >= 5 {
		info.Width, info.Height = info.Height, info.Width
	}
	return info, nil
}

// Fits reports whether a picture of this size may be decoded.
func Fits(w, h int) bool {
	return w > 0 && h > 0 && w <= maxSide && h <= maxSide && w*h <= MaxPixels
}

// Copy is a fresh picture, encoded as PNG or JPEG.
type Copy struct {
	Data          []byte
	Extension     string // png or jpg
	Width, Height int
}

// Render decodes a picture and writes a fresh copy, large or small. An
// animation gives its first frame.
func Render(b []byte, large bool) (out Copy, err error) {
	defer func() {
		// A decoder that meets something it did not expect has failed like
		// any other.
		if recover() != nil {
			out, err = Copy{}, errNot
		}
	}()
	info, err := Look(b)
	if err != nil {
		return out, err
	}
	defer takeRoom(b, info)()
	src, err := unpack(b, info)
	if err != nil {
		return out, err
	}
	from := src.Bounds()
	if !large {
		from = crop(from, info.turn, Stretch, Stretch)
	}
	w, h := target(from.Dx(), from.Dy(), large)
	dst := shrink(src, from, w, h)
	if convert := toSRGB(notes(b, info.Type, colorNote)); convert != nil {
		convert(dst)
	}
	dst = upright(dst, info.turn)
	out.Width, out.Height = dst.Rect.Dx(), dst.Rect.Dy()
	var buf bytes.Buffer
	// Flat color and sharp edges stay exact. A photograph stays small.
	if photo := info.Type == "image/jpeg" || info.Type == "image/webp"; photo && dst.Opaque() {
		out.Extension = "jpg"
		err = jpeg.Encode(&buf, dst, &jpeg.Options{Quality: 91})
	} else {
		out.Extension = "png"
		err = (&png.Encoder{CompressionLevel: png.BestSpeed}).Encode(&buf, dst)
	}
	out.Data = buf.Bytes()
	return out, err
}

func unpack(b []byte, info Info) (src image.Image, err error) {
	switch info.Type {
	case "image/png":
		src, err = png.Decode(bytes.NewReader(b))
	case "image/jpeg":
		src, err = jpeg.Decode(bytes.NewReader(b))
	case "image/gif":
		src, err = gif.Decode(bytes.NewReader(b))
	case "image/webp":
		src, err = webp.Decode(bytes.NewReader(b))
	}
	if err != nil || src == nil || src.Bounds().Empty() {
		return nil, errNot
	}
	return src, nil
}

// crop keeps what a chat shows of a very long picture: the top of a tall one,
// as a page is read, and the middle of a wide one.
func crop(r image.Rectangle, turn int, tall, wide float64) image.Rectangle {
	w, h := r.Dx(), r.Dy()
	if turn >= 5 {
		w, h = h, w
	}
	keep := image.Rect(0, 0, w, h)
	if most := max(int(float64(w)*tall), 1); h > most {
		keep.Max.Y = most
	} else if most := max(int(float64(h)*wide), 1); w > most {
		keep.Min.X = (w - most) / 2
		keep.Max.X = keep.Min.X + most
	}
	a := lying(keep.Min.X, keep.Min.Y, w, h, turn)
	b := lying(keep.Max.X-1, keep.Max.Y-1, w, h, turn)
	lo := image.Pt(min(a.X, b.X), min(a.Y, b.Y))
	hi := image.Pt(max(a.X, b.X)+1, max(a.Y, b.Y)+1)
	return image.Rectangle{lo, hi}.Add(r.Min).Intersect(r)
}

func target(w, h int, large bool) (int, int) {
	scale := 1.0
	if large {
		scale = min(scale, math.Sqrt(largePixels/(float64(w)*float64(h))), largeSide/float64(max(w, h)))
	} else {
		scale = min(scale, smallSide/float64(max(w, h)))
	}
	return max(int(math.Round(float64(w)*scale)), 1), max(int(math.Round(float64(h)*scale)), 1)
}

// lying finds where a point of the upright picture, w by h, is in the file.
func lying(x, y, w, h, turn int) image.Point {
	switch turn {
	case 2:
		return image.Pt(w-1-x, y)
	case 3:
		return image.Pt(w-1-x, h-1-y)
	case 4:
		return image.Pt(x, h-1-y)
	case 5:
		return image.Pt(y, x)
	case 6:
		return image.Pt(y, w-1-x)
	case 7:
		return image.Pt(h-1-y, w-1-x)
	case 8:
		return image.Pt(h-1-y, x)
	}
	return image.Pt(x, y)
}

func upright(src *image.RGBA, turn int) *image.RGBA {
	if turn <= 1 {
		return src
	}
	w, h := src.Rect.Dx(), src.Rect.Dy()
	if turn >= 5 {
		w, h = h, w
	}
	dst := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := range h {
		for x := range w {
			p := lying(x, y, w, h, turn)
			copy(dst.Pix[dst.PixOffset(x, y):][:4], src.Pix[src.PixOffset(p.X, p.Y):][:4])
		}
	}
	return dst
}
