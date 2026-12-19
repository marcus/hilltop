package picture

import (
	"bytes"
	"encoding/binary"
	"image"
	"image/color"
	"image/gif"
	"image/jpeg"
	"image/png"
	"math"
	"math/rand"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"testing"
)

// corners is a picture whose four quarters differ, so any turn shows.
func corners(w, h int) *image.NRGBA {
	m := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := range h {
		for x := range w {
			c := color.NRGBA{230, 30, 30, 255} // top left
			switch {
			case x >= w/2 && y < h/2:
				c = color.NRGBA{30, 200, 30, 255}
			case x < w/2 && y >= h/2:
				c = color.NRGBA{30, 30, 230, 255}
			case x >= w/2:
				c = color.NRGBA{240, 240, 30, 255}
			}
			m.Set(x, y, c)
		}
	}
	return m
}

func asPNG(m image.Image) []byte {
	var b bytes.Buffer
	png.Encode(&b, m)
	return b.Bytes()
}
func asJPEG(m image.Image) []byte {
	var b bytes.Buffer
	jpeg.Encode(&b, m, &jpeg.Options{Quality: 95})
	return b.Bytes()
}

func segment(mark byte, data []byte) []byte {
	out := []byte{0xff, mark, 0, 0}
	binary.BigEndian.PutUint16(out[2:], uint16(len(data)+2))
	return append(out, data...)
}

// withNotes puts segments at the start of a JPEG.
func withNotes(j []byte, segments ...[]byte) []byte {
	out := append([]byte{}, j[:2]...)
	for _, s := range segments {
		out = append(out, s...)
	}
	return append(out, j[2:]...)
}

func exif(turn uint16) []byte {
	b := []byte("Exif\x00\x00MM\x00*\x00\x00\x00\x08\x00\x01\x01\x12\x00\x03\x00\x00\x00\x01")
	b = binary.BigEndian.AppendUint16(b, turn)
	return segment(0xe1, append(b, 0, 0, 0, 0, 0, 0))
}

func near(a, b color.Color, by int) bool {
	r, g, bl, _ := a.RGBA()
	x, y, z, _ := b.RGBA()
	d := func(p, q uint32) bool { return int(math.Abs(float64(p>>8)-float64(q>>8))) <= by }
	return d(r, x) && d(g, y) && d(bl, z)
}

func decode(t *testing.T, c Copy) image.Image {
	t.Helper()
	m, kind, err := image.Decode(bytes.NewReader(c.Data))
	if err != nil || (kind == "jpeg") != (c.Extension == "jpg") || m.Bounds().Dx() != c.Width || m.Bounds().Dy() != c.Height {
		t.Fatalf("%s %dx%d: %v", c.Extension, c.Width, c.Height, err)
	}
	return m
}

// A photo is shown the way it was held, for all eight ways to write that down.
func TestPicturesAreUpright(t *testing.T) {
	want := corners(120, 80)
	for turn := 1; turn <= 8; turn++ {
		// Lay the picture down the way a camera would have.
		w, h := 120, 80
		if turn >= 5 {
			w, h = h, w
		}
		lain := image.NewNRGBA(image.Rect(0, 0, w, h))
		for y := range 80 {
			for x := range 120 {
				p := lying(x, y, 120, 80, turn)
				lain.Set(p.X, p.Y, want.At(x, y))
			}
		}
		b := withNotes(asJPEG(lain), exif(uint16(turn)))
		if info, err := Look(b); err != nil || info.Width != 120 || info.Height != 80 {
			t.Fatalf("turn %d: %+v %v", turn, info, err)
		}
		for _, large := range []bool{false, true} {
			c, err := Render(b, large)
			if err != nil {
				t.Fatal(err)
			}
			got := decode(t, c)
			for _, p := range []image.Point{{20, 15}, {100, 15}, {20, 65}, {100, 65}} {
				if !near(got.At(p.X, p.Y), want.At(p.X, p.Y), 12) {
					t.Errorf("turn %d: %v at %v, want %v", turn, got.At(p.X, p.Y), p, want.At(p.X, p.Y))
				}
			}
		}
	}
}

// header is the start of a PNG that claims to be very large.
func header(w, h uint32) []byte {
	b := asPNG(corners(2, 2))
	binary.BigEndian.PutUint32(b[16:], w)
	binary.BigEndian.PutUint32(b[20:], h)
	// The size is covered by a checksum.
	crc := uint32(0xffffffff)
	for _, x := range b[12:29] {
		crc ^= uint32(x)
		for range 8 {
			crc = crc>>1 ^ 0xedb88320*(crc&1)
		}
	}
	binary.BigEndian.PutUint32(b[29:], ^crc)
	return b
}

// A small file that claims to be enormous is refused before anything is set
// aside for it.
func TestAnEnormousPictureIsRefused(t *testing.T) {
	var g bytes.Buffer
	gif.Encode(&g, corners(4, 4), nil)
	big := g.Bytes()
	binary.LittleEndian.PutUint16(big[6:], 65535)
	binary.LittleEndian.PutUint16(big[8:], 65535)
	j := asJPEG(corners(8, 8))
	for i := range j {
		if j[i] == 0xff && j[i+1] == 0xc0 {
			binary.BigEndian.PutUint32(j[i+5:], 0xffffffff)
			break
		}
	}
	var before, after runtime.MemStats
	runtime.ReadMemStats(&before)
	for name, b := range map[string][]byte{"png": header(50000, 50000), "thin png": header(1<<30, 1), "gif": big, "jpeg": j} {
		if info, err := Look(b); err == nil {
			t.Errorf("%s: %+v", name, info)
		}
		if _, err := Render(b, true); err == nil {
			t.Errorf("%s was decoded", name)
		}
	}
	runtime.ReadMemStats(&after)
	if used := after.TotalAlloc - before.TotalAlloc; used > 8<<20 {
		t.Errorf("%d MB set aside", used>>20)
	}
	if info, err := Look(header(8064, 6048)); err != nil {
		t.Errorf("a 48 megapixel photo: %+v %v", info, err)
	}
}

// Damaged files fail and nothing worse, whatever is wrong with them.
func TestDamagedPicturesOnlyFail(t *testing.T) {
	var g bytes.Buffer
	gif.Encode(&g, corners(40, 30), nil)
	photo := withNotes(asJPEG(corners(60, 40)), exif(6), segment(0xe2, append([]byte("ICC_PROFILE\x00\x01\x01"), displayP3()...)))
	random := rand.New(rand.NewSource(18))
	for _, whole := range [][]byte{asPNG(corners(60, 40)), photo, g.Bytes()} {
		if _, err := Render(whole, false); err != nil {
			t.Fatal(err)
		}
		for range 1500 {
			b := bytes.Clone(whole)
			switch random.Intn(3) {
			case 0:
				b = b[:random.Intn(len(b))]
			case 1:
				for range 1 + random.Intn(8) {
					b[random.Intn(len(b))] = byte(random.Intn(256))
				}
			case 2:
				at := random.Intn(len(b) - 4)
				binary.BigEndian.PutUint32(b[at:], random.Uint32())
			}
			Look(b)
			Render(b, random.Intn(2) == 0)
		}
	}
	for _, b := range [][]byte{nil, []byte("hello"), []byte("%PDF-1.7"), []byte("<svg xmlns='http://www.w3.org/2000/svg'/>"), []byte("RIFF\x00\x00\x00\x00WEBP"), []byte("II*\x00"), []byte("\x00\x00\x00\x18ftypheic")} {
		if _, err := Render(b, false); err == nil {
			t.Errorf("%q is not one of the four", b)
		}
	}
}

func TestSizes(t *testing.T) {
	for _, x := range []struct{ w, h, smallW, smallH, largeW, largeH int }{
		{40, 30, 40, 30, 40, 30}, // never made larger
		{3000, 2000, 1200, 800, 3000, 2000},
		{300, 6000, 300, 900, 300, 6000}, // a long page keeps its top
		{6000, 300, 900, 300, 6000, 300},
		{6000, 4000, 1200, 800, 4243, 2828},
	} {
		b := asPNG(corners(x.w, x.h))
		small, err := Render(b, false)
		if err != nil || small.Width != x.smallW || small.Height != x.smallH {
			t.Errorf("%dx%d small: %dx%d %v", x.w, x.h, small.Width, small.Height, err)
		}
		large, err := Render(b, true)
		if err != nil || large.Width != x.largeW || large.Height != x.largeH {
			t.Errorf("%dx%d large: %dx%d %v", x.w, x.h, large.Width, large.Height, err)
		}
	}
	tall, _ := Render(asPNG(corners(300, 6000)), false)
	if got := decode(t, tall).At(10, 890); !near(got, color.NRGBA{230, 30, 30, 255}, 1) {
		t.Errorf("not the top: %v", got)
	}
}

func TestShrinkingAverages(t *testing.T) {
	// A fine checkerboard turns gray, and flat color stays exactly as it was.
	board := image.NewGray(image.Rect(0, 0, 400, 400))
	for i := range board.Pix {
		if (i/400+i%400)%2 == 0 {
			board.Pix[i] = 255
		}
	}
	for _, size := range []int{200, 100, 133, 37, 1} {
		m := shrink(board, board.Rect, size, size)
		for i := 0; i < len(m.Pix); i += 4 {
			if v := int(m.Pix[i]); v < 108 || v > 147 || m.Pix[i+3] != 255 {
				t.Fatalf("at %d: %v", size, m.Pix[i:i+4])
			}
		}
	}
	flat := image.NewNRGBA(image.Rect(0, 0, 301, 77))
	for i := range flat.Pix {
		flat.Pix[i] = []uint8{21, 101, 204, 255}[i%4]
	}
	for _, size := range [][2]int{{301, 77}, {300, 76}, {150, 40}, {7, 3}} {
		m := shrink(flat, flat.Rect, size[0], size[1])
		for i := 0; i < len(m.Pix); i += 4 {
			if !bytes.Equal(m.Pix[i:i+4], []byte{21, 101, 204, 255}) {
				t.Fatalf("at %v pixel %d is %v", size, i/4, m.Pix[i:i+4])
			}
		}
	}
}

func s15(v float64) []byte {
	return binary.BigEndian.AppendUint32(nil, uint32(int32(math.Round(v*65536))))
}

// displayP3 writes the profile of a Mac or iPhone screen.
func displayP3() []byte {
	xyz := func(x, y, z float64) []byte {
		return append([]byte("XYZ \x00\x00\x00\x00"), append(append(s15(x), s15(y)...), s15(z)...)...)
	}
	curve := []byte("para\x00\x00\x00\x00\x00\x03\x00\x00")
	for _, v := range []float64{2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045} {
		curve = append(curve, s15(v)...)
	}
	tags := []struct {
		name string
		data []byte
	}{
		{"rXYZ", xyz(0.515102, 0.241182, -0.001050)}, {"gXYZ", xyz(0.291965, 0.692236, 0.041882)}, {"bXYZ", xyz(0.157153, 0.066582, 0.784378)},
		{"rTRC", curve}, {"gTRC", curve}, {"bTRC", curve},
	}
	out := make([]byte, 128)
	copy(out[16:], "RGB XYZ ")
	out = binary.BigEndian.AppendUint32(out, uint32(len(tags)))
	at := 132 + len(tags)*12
	var body []byte
	for _, x := range tags {
		out = append(out, x.name...)
		out = binary.BigEndian.AppendUint32(out, uint32(at+len(body)))
		out = binary.BigEndian.AppendUint32(out, uint32(len(x.data)))
		body = append(body, x.data...)
	}
	return append(out, body...)
}

// Colors look the same without the profile that came with them.
func TestColorsAreConverted(t *testing.T) {
	convert := toSRGB(displayP3())
	if convert == nil {
		t.Fatal("no conversion")
	}
	for _, x := range [][2][3]uint8{
		{{234, 51, 35}, {255, 0, 0}}, // sRGB's red, green and blue, written in Display P3
		{{117, 251, 76}, {0, 255, 0}},
		{{0, 0, 245}, {0, 0, 255}},
		{{128, 128, 128}, {128, 128, 128}},
		{{255, 255, 255}, {255, 255, 255}},
	} {
		m := image.NewRGBA(image.Rect(0, 0, 1, 1))
		copy(m.Pix, []byte{x[0][0], x[0][1], x[0][2], 255})
		convert(m)
		if !near(m.At(0, 0), color.NRGBA{x[1][0], x[1][1], x[1][2], 255}, 12) {
			t.Errorf("%v became %v, want %v", x[0], m.Pix, x[1])
		}
	}
	b := withNotes(asJPEG(corners(60, 40)), segment(0xe2, append([]byte("ICC_PROFILE\x00\x01\x01"), displayP3()...)), segment(0xfe, []byte("taken at home")))
	c, err := Render(b, true)
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(c.Data, []byte("ICC_PROFILE")) || bytes.Contains(c.Data, []byte("taken at home")) {
		t.Error("the copy carries notes from the original")
	}
	if got := decode(t, c).At(10, 10); near(got, color.NRGBA{230, 30, 30, 255}, 8) {
		t.Errorf("the profile was ignored: %v", got)
	}
}

func TestTransparencyIsKept(t *testing.T) {
	m := image.NewNRGBA(image.Rect(0, 0, 20, 20))
	for i := 0; i < len(m.Pix); i += 4 {
		copy(m.Pix[i:], []byte{200, 40, 40, 128})
	}
	c, err := Render(asPNG(m), false)
	if err != nil || c.Extension != "png" {
		t.Fatal(c.Extension, err)
	}
	if _, _, _, a := decode(t, c).At(5, 5).RGBA(); a>>8 != 128 {
		t.Errorf("alpha %d", a>>8)
	}
}

// drawnOver is a progressive JPEG that says nothing new, n times. Each pass
// goes over every block of a large picture and takes a few bytes.
func drawnOver(n, side int) []byte {
	var b bytes.Buffer
	b.WriteString("\xff\xd8")
	b.Write(segment(0xdb, append([]byte{0}, bytes.Repeat([]byte{1}, 64)...)))
	b.Write(segment(0xc2, []byte{8, byte(side >> 8), byte(side), byte(side >> 8), byte(side), 1, 1, 0x11, 0}))
	// One code, for "the next 16384 blocks or more are empty".
	b.Write(segment(0xc4, slices.Concat([]byte{0x10, 1}, make([]byte, 15), []byte{0xe0})))
	blocks := ((side + 7) / 8) * ((side + 7) / 8)
	bits := strings.Repeat("0"+"10101010101010", blocks/27306+1)
	bits += strings.Repeat("0", (8-len(bits)%8)%8)
	for range n {
		b.Write(segment(0xda, []byte{1, 1, 0, 1, 63, 0}))
		for i := 0; i < len(bits); i += 8 {
			v, _ := strconv.ParseUint(bits[i:i+8], 2, 8)
			b.WriteByte(byte(v))
		}
	}
	b.WriteString("\xff\xd9")
	return b.Bytes()
}

// A small file can ask to be drawn thousands of times over.
func TestAJPEGIsNotDrawnForever(t *testing.T) {
	if _, err := Render(drawnOver(maxPasses, 64), false); err != nil {
		t.Errorf("a patient picture: %v", err)
	}
	if _, err := Look(drawnOver(maxPasses+1, 7000)); err == nil {
		t.Error("too many passes were accepted")
	}
	if _, err := Render(drawnOver(5000, 7000), false); err == nil {
		t.Error("it was drawn")
	}
	// Passes are counted to the end of the picture. What a phone adds after it,
	// such as a short film, can hold any bytes at all.
	film := append(asJPEG(corners(16, 16)), bytes.Repeat([]byte("\xff\xda\x00\x02"), 500)...)
	if _, err := Look(film); err != nil {
		t.Errorf("a picture with a film behind it: %v", err)
	}
	// Nor do they count inside a note.
	noted := withNotes(asJPEG(corners(16, 16)), segment(0xef, bytes.Repeat([]byte("\xff\xda"), 500)))
	if _, err := Look(noted); err != nil {
		t.Errorf("a picture with a strange note: %v", err)
	}
}

func TestLookReaderMatchesLook(t *testing.T) {
	exif := func(turn uint16) []byte {
		tiff := make([]byte, 8+2+12+4)
		copy(tiff, "II*\x00")
		binary.LittleEndian.PutUint32(tiff[4:], 8)
		binary.LittleEndian.PutUint16(tiff[8:], 1)
		binary.LittleEndian.PutUint16(tiff[10:], 0x0112)
		binary.LittleEndian.PutUint16(tiff[12:], 3)
		binary.LittleEndian.PutUint32(tiff[14:], 1)
		binary.LittleEndian.PutUint16(tiff[18:], turn)
		return tiff
	}
	pngChunk := func(kind string, data []byte) []byte {
		b := make([]byte, 8+len(data)+4)
		binary.BigEndian.PutUint32(b, uint32(len(data)))
		copy(b[4:], kind)
		copy(b[8:], data)
		return b
	}
	webpChunk := func(kind string, data []byte) []byte {
		b := make([]byte, 8+len(data)+len(data)%2)
		copy(b[:4], kind)
		binary.LittleEndian.PutUint32(b[4:], uint32(len(data)))
		copy(b[8:], data)
		return b
	}
	vp8x := make([]byte, 10)
	vp8x[0] = 0x08 // EXIF present
	// 60x40 canvas stored as width-1 and height-1 in 24-bit little-endian.
	vp8x[4], vp8x[7] = 59, 39
	// Include an odd-length chunk before EXIF to verify padding skips.
	webpBody := slices.Concat([]byte("WEBP"), webpChunk("VP8X", vp8x), webpChunk("JUNK", []byte("abc")), webpChunk("EXIF", append([]byte("Exif\x00\x00"), exif(6)...)))
	rotatedWebP := make([]byte, 8+len(webpBody))
	copy(rotatedWebP[:4], "RIFF")
	binary.LittleEndian.PutUint32(rotatedWebP[4:], uint32(len(webpBody)))
	copy(rotatedWebP[8:], webpBody)
	var gifBuf bytes.Buffer
	if err := gif.Encode(&gifBuf, corners(60, 40), nil); err != nil {
		t.Fatal(err)
	}
	basePNG := asPNG(corners(60, 40))
	exifPNG := slices.Concat(basePNG[:33], pngChunk("eXIf", exif(6)), basePNG[33:])
	cases := []struct {
		name string
		data []byte
		ok   bool
	}{
		{"png", basePNG, true},
		{"png rotated", exifPNG, true},
		{"gif", gifBuf.Bytes(), true},
		{"webp rotated", rotatedWebP, true},
		{"jpeg", asJPEG(corners(60, 40)), true},
		{"jpeg rotated", withNotes(asJPEG(corners(60, 40)), segment(0xe1, append([]byte("Exif\x00\x00"), exif(8)...))), true},
		{"jpeg with trailing junk", append(asJPEG(corners(16, 16)), bytes.Repeat([]byte("\xff\xda\x00\x02"), 500)...), true},
		{"jpeg too many passes", drawnOver(maxPasses+1, 7000), false},
		{"not a picture", []byte("plain text file"), false},
		{"empty", nil, false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			want, wantErr := Look(tc.data)
			got, gotErr := LookReader(bytes.NewReader(tc.data))
			if (wantErr == nil) != tc.ok || (gotErr == nil) != tc.ok {
				t.Fatalf("Look err=%v LookReader err=%v wantOk=%v", wantErr, gotErr, tc.ok)
			}
			if tc.ok && got != want {
				t.Fatalf("LookReader=%+v, Look=%+v", got, want)
			}
		})
	}
	// A huge trailing payload after a JPEG still measures cleanly with LookReader.
	big := append(asJPEG(corners(40, 20)), make([]byte, 2<<20)...)
	if info, err := LookReader(bytes.NewReader(big)); err != nil || info.Width != 40 || info.Height != 20 {
		t.Fatalf("big jpeg: %+v %v", info, err)
	}
}
