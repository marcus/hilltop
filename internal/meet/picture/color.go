package picture

import (
	"encoding/binary"
	"image"
	"math"
)

// A screenshot from a Mac or a photo from a phone says what its colors mean
// with a profile. Without it they would look dull or wrong, and handing the
// profile on would give an app something else of a stranger's to read. So the
// colors are converted here to sRGB, which every screen understands.

type matrix [9]float64

func (m matrix) times(r, g, b float64) (x, y, z float64) {
	return m[0]*r + m[1]*g + m[2]*b, m[3]*r + m[4]*g + m[5]*b, m[6]*r + m[7]*g + m[8]*b
}

// fromD50 turns the space profiles meet in into linear sRGB.
var fromD50 = matrix{
	3.1341864, -1.6172090, -0.4906941,
	-0.9787485, 1.9161301, 0.0334334,
	0.0719639, -0.2289939, 1.4057537,
}

// toSRGB makes a conversion from a profile. It is nil when there is nothing
// to do: no profile, one that is sRGB already, or a kind not read here.
func toSRGB(icc []byte) func(*image.RGBA) {
	if len(icc) < 132 || string(icc[16:20]) != "RGB " || string(icc[20:24]) != "XYZ " {
		return nil
	}
	var m matrix
	var curves [3][256]float64
	for i, name := range []string{"r", "g", "b"} {
		x := tag(icc, name+"XYZ")
		if len(x) < 20 || string(x[:4]) != "XYZ " {
			return nil
		}
		for k := range 3 {
			m[k*3+i] = fixed(x[8+k*4:])
		}
		curve := curveOf(tag(icc, name+"TRC"))
		if curve == nil {
			return nil
		}
		for v := range 256 {
			curves[i][v] = curve(float64(v) / 255)
		}
	}
	convert := func(r, g, b uint8) (float64, float64, float64) {
		return fromD50.times(m.times(curves[0][r], curves[1][g], curves[2][b]))
	}
	// Most profiles are sRGB under one name or another.
	same := true
	for _, c := range [][3]uint8{{255, 255, 255}, {255, 0, 0}, {0, 255, 0}, {0, 0, 255}, {128, 128, 128}, {32, 32, 32}, {200, 120, 40}} {
		r, g, b := convert(c[0], c[1], c[2])
		for i, v := range []float64{r, g, b} {
			same = same && math.Abs(float64(encode(v))-float64(c[i])) <= 1
		}
	}
	if same {
		return nil
	}
	return func(img *image.RGBA) {
		for i := 0; i+3 < len(img.Pix); i += 4 {
			p := img.Pix[i : i+4 : i+4]
			a := uint32(p[3])
			if a == 0 {
				continue
			}
			c := [3]uint8{p[0], p[1], p[2]}
			if a < 255 { // stored multiplied by how opaque it is
				for k := range c {
					c[k] = uint8(min((uint32(c[k])*255+a/2)/a, 255))
				}
			}
			r, g, b := convert(c[0], c[1], c[2])
			p[0], p[1], p[2] = encode(r), encode(g), encode(b)
			if a < 255 {
				for k := range 3 {
					p[k] = uint8((uint32(p[k])*a + 127) / 255)
				}
			}
		}
	}
}

// encoded is the sRGB curve at 4096 steps.
var encoded = func() (t [4097]uint8) {
	for i := range t {
		v := float64(i) / 4096
		if v <= 0.0031308 {
			v *= 12.92
		} else {
			v = 1.055*math.Pow(v, 1/2.4) - 0.055
		}
		t[i] = uint8(v*255 + 0.5)
	}
	return
}()

func encode(v float64) uint8 {
	if !(v > 0) { // a damaged profile can give something that is no number
		return 0
	}
	return encoded[int(min(v, 1)*4096+0.5)]
}

// tag finds one entry of a profile.
func tag(icc []byte, name string) []byte {
	n := min(binary.BigEndian.Uint32(icc[128:]), 200)
	for i := range int(n) {
		at := 132 + i*12
		if at+12 > len(icc) {
			return nil
		}
		if string(icc[at:at+4]) == name {
			from, size := uint64(binary.BigEndian.Uint32(icc[at+4:])), uint64(binary.BigEndian.Uint32(icc[at+8:]))
			if from+size > uint64(len(icc)) {
				return nil
			}
			return icc[from : from+size]
		}
	}
	return nil
}

func fixed(b []byte) float64 { return float64(int32(binary.BigEndian.Uint32(b))) / 65536 }

// curveOf reads how a channel's numbers become light: a power, a table, or
// one of the standard formulas.
func curveOf(b []byte) func(float64) float64 {
	if len(b) < 12 {
		return nil
	}
	switch string(b[:4]) {
	case "curv":
		n := int(binary.BigEndian.Uint32(b[8:]))
		switch {
		case n == 0:
			return func(x float64) float64 { return x }
		case n == 1 && len(b) >= 14:
			g := float64(binary.BigEndian.Uint16(b[12:])) / 256
			return func(x float64) float64 { return math.Pow(x, g) }
		case n > 1 && n <= 65536 && len(b) >= 12+n*2:
			return func(x float64) float64 {
				at := x * float64(n-1)
				i := min(int(at), n-2)
				lo, hi := float64(binary.BigEndian.Uint16(b[12+i*2:])), float64(binary.BigEndian.Uint16(b[14+i*2:]))
				return (lo + (hi-lo)*(at-float64(i))) / 65535
			}
		}
	case "para":
		kind := int(binary.BigEndian.Uint16(b[8:]))
		counts := []int{1, 3, 4, 5, 7}
		if kind >= len(counts) || len(b) < 12+counts[kind]*4 {
			return nil
		}
		var p [7]float64
		for i := range counts[kind] {
			p[i] = fixed(b[12+i*4:])
		}
		g, a, bb, c, d, e, f := p[0], p[1], p[2], p[3], p[4], p[5], p[6]
		switch kind {
		case 0:
			return func(x float64) float64 { return math.Pow(x, g) }
		case 1, 2:
			return func(x float64) float64 {
				if a != 0 && x >= -bb/a {
					return math.Pow(a*x+bb, g) + c
				}
				return c
			}
		default:
			return func(x float64) float64 {
				if x >= d {
					return math.Pow(a*x+bb, g) + e
				}
				return c*x + f
			}
		}
	}
	return nil
}
