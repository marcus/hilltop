package picture

import (
	"image"
	"image/draw"
)

// shrink copies part of a picture at w by h, which is never larger. Every
// pixel is the average of the area it covers. It holds one row of the original
// at a time, so a large picture costs no more memory than decoding it did.
func shrink(src image.Image, from image.Rectangle, w, h int) *image.RGBA {
	dst := image.NewRGBA(image.Rect(0, 0, w, h))
	sw, sh := from.Dx(), from.Dy()
	line := image.NewRGBA(image.Rect(0, 0, sw, 1))
	spans := cover(sw, w)
	narrow, sum := make([]float32, w*4), make([]float32, w*4)
	tall := float64(sh) / float64(h)
	y := 0
	finish := func() {
		row := dst.Pix[y*dst.Stride:][:w*4]
		for i, v := range sum {
			row[i] = uint8(min(v+0.5, 255))
			sum[i] = 0
		}
		y++
	}
	for sy := range sh {
		draw.Draw(line, line.Rect, src, image.Pt(from.Min.X, from.Min.Y+sy), draw.Src)
		for x, s := range spans {
			var r, g, b, a float32
			for i := s.first; i <= s.last; i++ {
				k := s.whole
				if i == s.first {
					k = s.start
				} else if i == s.last {
					k = s.end
				}
				p := line.Pix[i*4:][:4]
				r, g, b, a = r+k*float32(p[0]), g+k*float32(p[1]), b+k*float32(p[2]), a+k*float32(p[3])
			}
			n := narrow[x*4:][:4]
			n[0], n[1], n[2], n[3] = r, g, b, a
		}
		// A row of the original belongs to one row here, or is shared by two.
		for top := float64(sy); y < h; {
			end := float64(y+1) * tall
			k := float32((min(end, float64(sy+1)) - top) / tall)
			for i, v := range narrow {
				sum[i] += k * v
			}
			if end > float64(sy+1)+1e-9 {
				break
			}
			finish()
			if top = end; top >= float64(sy+1)-1e-9 {
				break
			}
		}
	}
	if y < h { // rounding can leave the last row open
		finish()
	}
	return dst
}

// span is the part of a row one pixel averages, and how much each end counts.
type span struct {
	first, last       int
	start, whole, end float32
}

func cover(from, to int) []span {
	out := make([]span, to)
	wide := float64(from) / float64(to)
	for x := range out {
		a, b := float64(x)*wide, min(float64(x+1)*wide, float64(from))
		s := span{first: min(int(a), from-1), whole: float32(1 / wide)}
		s.last = max(min(int(b), from-1), s.first)
		if s.last > s.first {
			s.start = float32((float64(s.first+1) - a) / wide)
			s.end = float32((b - float64(s.last)) / wide)
		} else {
			s.start = 1
		}
		out[x] = s
	}
	return out
}
