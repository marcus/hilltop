package picture

import (
	"bytes"
	"encoding/binary"
	"hash/crc32"
	"image"
	"image/draw"
	"image/jpeg"
	"image/png"
	"regexp"
)

// Whole gives a picture at its own size, for somebody to draw on: the right way
// up and in sRGB, with none of the file's notes.
func Whole(b []byte) (out *image.RGBA, info Info, err error) {
	defer func() {
		if recover() != nil {
			out, err = nil, errNot
		}
	}()
	if info, err = Look(b); err != nil {
		return nil, info, err
	}
	defer takeRoom(b, info)()
	src, err := unpack(b, info)
	if err != nil {
		return nil, info, err
	}
	r := src.Bounds()
	dst := image.NewRGBA(image.Rect(0, 0, r.Dx(), r.Dy()))
	draw.Draw(dst, dst.Rect, src, r.Min, draw.Src)
	if convert := toSRGB(notes(b, info.Type, colorNote)); convert != nil {
		convert(dst)
	}
	return upright(dst, info.turn), info, nil
}

var moment = regexp.MustCompile(`^\d{4}:\d\d:\d\d \d\d:\d\d:\d\d$`)

// Taken is when a camera says it took the picture, or empty. It is the one note
// that is kept when somebody draws on a photo.
func Taken(b []byte) string {
	tiff := notes(b, Type(b), exifNote)
	kind, value, order := field(tiff, 0, 0x8769) // where the camera's own list is
	if kind != 4 {
		return ""
	}
	at := int64(order.Uint32(value))
	if at == 0 {
		return ""
	}
	if kind, value, order = field(tiff, at, 0x9003); kind != 2 {
		return ""
	}
	at = int64(order.Uint32(value))
	if at+19 > int64(len(tiff)) || !moment.Match(tiff[at:at+19]) {
		return ""
	}
	return string(tiff[at : at+19])
}

// Encode writes finished pixels as a PNG or a JPEG. The only note in the file is
// when the photo was taken, if that is given.
func Encode(img image.Image, asJPEG bool, taken string) ([]byte, error) {
	var buf bytes.Buffer
	if asJPEG {
		if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: 92}); err != nil || taken == "" {
			return buf.Bytes(), err
		}
		note := append([]byte("Exif\x00\x00"), takenNote(taken)...)
		head := binary.BigEndian.AppendUint16([]byte{0xff, 0xe1}, uint16(len(note)+2))
		return insert(buf.Bytes(), 2, append(head, note...)), nil
	}
	if err := png.Encode(&buf, img); err != nil || taken == "" {
		return buf.Bytes(), err
	}
	note := append([]byte("eXIf"), takenNote(taken)...)
	chunk := binary.BigEndian.AppendUint32(nil, uint32(len(note)-4))
	chunk = binary.BigEndian.AppendUint32(append(chunk, note...), crc32.ChecksumIEEE(note))
	return insert(buf.Bytes(), 33, chunk), nil // after the header
}

func insert(b []byte, at int, what []byte) []byte {
	return append(append(append(make([]byte, 0, len(b)+len(what)), b[:at]...), what...), b[at:]...)
}

// takenNote is EXIF with nothing in it but the time.
func takenNote(taken string) []byte {
	o := binary.BigEndian
	field := func(b []byte, name, kind uint16, count, value uint32) []byte {
		return o.AppendUint32(o.AppendUint32(o.AppendUint16(o.AppendUint16(b, name), kind), count), value)
	}
	b := []byte("MM\x00*\x00\x00\x00\x08\x00\x01")
	b = append(field(b, 0x8769, 4, 1, 26), 0, 0, 0, 0)
	b = append(field(append(b, 0, 1), 0x9003, 2, 20, 44), 0, 0, 0, 0)
	return append(append(b, taken...), 0)
}
