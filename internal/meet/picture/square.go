package picture

import (
	"bytes"
	"image"
	"image/color"
	"image/draw"
	"image/jpeg"
)

// SquareSide is the most a profile picture has each way. The largest one on any
// screen is 96 points, which is 288 pixels on the sharpest phone, and a tablet
// or a later design gets some room.
const SquareSide = 512

// Square gives a fresh JPEG of the middle of a picture, for someone's icon.
func Square(b []byte) (Copy, error) { return square(b, SquareSide) }

// Reaction fits a 32 point button on the sharpest phone.
func Reaction(b []byte) (Copy, error) { return square(b, 96) }

func square(b []byte, limit int) (out Copy, err error) {
	defer func() {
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
	// The middle is the middle whichever way up the file is.
	all := src.Bounds()
	side := min(all.Dx(), all.Dy())
	from := image.Rect(0, 0, side, side).Add(all.Min).Add(image.Pt((all.Dx()-side)/2, (all.Dy()-side)/2))
	to := min(side, limit)
	dst := shrink(src, from, to, to)
	if convert := toSRGB(notes(b, info.Type, colorNote)); convert != nil {
		convert(dst)
	}
	dst = upright(dst, info.turn)
	flat := image.NewRGBA(dst.Rect)
	draw.Draw(flat, flat.Rect, image.NewUniform(color.White), image.Point{}, draw.Src)
	draw.Draw(flat, flat.Rect, dst, dst.Rect.Min, draw.Over)
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, flat, &jpeg.Options{Quality: 85}); err != nil {
		return Copy{}, err
	}
	return Copy{Data: buf.Bytes(), Extension: "jpg", Width: to, Height: to}, nil
}
