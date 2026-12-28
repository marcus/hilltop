package picture

import (
	"bytes"
	"image"
	"image/color"
	"image/draw"
	"image/jpeg"
	"math"
)

// The picture on the card of a link. It travels inside the message, and stays
// there as long as the message does, so it is small.
const (
	CardBytes  = 64 << 10
	cardSide   = 720
	cardPixels = 30_000_000
	cardLeast  = 200 // anything narrower is an icon
	cardTall   = 1.25
	cardWide   = 2.5
)

// Card gives a fresh JPEG of a site's picture that fits in a message.
func Card(b []byte) (out Copy, err error) {
	defer func() {
		if recover() != nil {
			out, err = Copy{}, errNot
		}
	}()
	info, err := Look(b)
	if err != nil || info.Width < cardLeast || info.Height < cardLeast/2 || info.Width*info.Height > cardPixels {
		return out, errNot
	}
	defer takeRoom(b, info)()
	src, err := unpack(b, info)
	if err != nil {
		return out, err
	}
	from := crop(src.Bounds(), info.turn, cardTall, cardWide)
	scale := min(1, cardSide/float64(max(from.Dx(), from.Dy())))
	size := func(n int) int { return max(int(math.Round(float64(n)*scale)), 1) }
	dst := shrink(src, from, size(from.Dx()), size(from.Dy()))
	if convert := toSRGB(notes(b, info.Type, colorNote)); convert != nil {
		convert(dst)
	}
	dst = upright(dst, info.turn)
	for {
		flat := image.NewRGBA(dst.Rect)
		draw.Draw(flat, flat.Rect, image.NewUniform(color.White), image.Point{}, draw.Src)
		draw.Draw(flat, flat.Rect, dst, dst.Rect.Min, draw.Over)
		for _, quality := range []int{82, 72, 60} {
			var buf bytes.Buffer
			if err := jpeg.Encode(&buf, flat, &jpeg.Options{Quality: quality}); err != nil {
				return Copy{}, err
			}
			if buf.Len() <= CardBytes {
				return Copy{Data: buf.Bytes(), Extension: "jpg", Width: flat.Rect.Dx(), Height: flat.Rect.Dy()}, nil
			}
		}
		dst = shrink(dst, dst.Rect, max(dst.Rect.Dx()*4/5, 1), max(dst.Rect.Dy()*4/5, 1))
	}
}
