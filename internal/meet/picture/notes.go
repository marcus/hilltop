package picture

import (
	"bytes"
	"compress/zlib"
	"encoding/binary"
	"io"
	"slices"
)

// Files carry notes beside their pixels. Two matter for drawing one right:
// which way up it was taken, and what its colors mean.
type note int

const (
	exifNote note = iota
	colorNote
)

// The most a color profile may hold. Real ones are a few kilobytes.
const maxProfile = 4 << 20

// notes finds one kind of note, or nothing.
func notes(b []byte, kind string, want note) []byte {
	switch kind {
	case "image/jpeg":
		return jpegNotes(b, want)
	case "image/png":
		return pngNotes(b, want)
	case "image/webp":
		return webpNotes(b, want)
	}
	return nil
}

func jpegNotes(b []byte, want note) []byte {
	parts := map[int][]byte{} // a profile may be split over several segments
	for i := 2; i+4 <= len(b) && b[i] == 0xff; {
		mark := b[i+1]
		if mark == 0xff { // padding
			i++
			continue
		}
		if mark == 0xda || mark == 0xd9 { // the pixels begin
			break
		}
		n := int(binary.BigEndian.Uint16(b[i+2:]))
		if n < 2 || i+2+n > len(b) {
			break
		}
		seg := b[i+4 : i+2+n]
		if mark == 0xe1 && want == exifNote {
			if tiff, ok := bytes.CutPrefix(seg, []byte("Exif\x00\x00")); ok {
				return tiff
			}
		}
		if mark == 0xe2 && want == colorNote {
			if icc, ok := bytes.CutPrefix(seg, []byte("ICC_PROFILE\x00")); ok && len(icc) > 2 {
				parts[int(icc[0])] = icc[2:]
			}
		}
		i += 2 + n
	}
	var order []int
	for k := range parts {
		order = append(order, k)
	}
	slices.Sort(order)
	var out []byte
	for _, k := range order {
		out = append(out, parts[k]...)
	}
	return out
}

func pngNotes(b []byte, want note) []byte {
	for i := 8; i+12 <= len(b); {
		n := int(binary.BigEndian.Uint32(b[i:]))
		if n < 0 || n > len(b)-i-12 {
			return nil
		}
		data := b[i+8 : i+8+n]
		switch string(b[i+4 : i+8]) {
		case "eXIf":
			if want == exifNote {
				return data
			}
		case "iCCP":
			if want == colorNote {
				_, rest, ok := bytes.Cut(data, []byte{0})
				if !ok || len(rest) < 1 || rest[0] != 0 {
					return nil
				}
				z, err := zlib.NewReader(bytes.NewReader(rest[1:]))
				if err != nil {
					return nil
				}
				out, err := io.ReadAll(io.LimitReader(z, maxProfile+1))
				if err != nil || len(out) > maxProfile {
					return nil
				}
				return out
			}
		case "IEND":
			return nil
		}
		i += 12 + n
	}
	return nil
}

func webpNotes(b []byte, want note) []byte {
	for i := 12; i+8 <= len(b); {
		n := int(binary.LittleEndian.Uint32(b[i+4:]))
		if n < 0 || n > len(b)-i-8 {
			return nil
		}
		data := b[i+8 : i+8+n]
		switch string(b[i : i+4]) {
		case "EXIF":
			if want == exifNote {
				return bytes.TrimPrefix(data, []byte("Exif\x00\x00"))
			}
		case "ICCP":
			if want == colorNote {
				return data
			}
		}
		i += 8 + n + n%2
	}
	return nil
}

// orientation reads the one EXIF field that matters here. 1 is the right way
// up, and the answer for anything unclear.
func orientation(tiff []byte) int {
	if len(tiff) < 8 {
		return 1
	}
	var order binary.ByteOrder
	switch string(tiff[:4]) {
	case "II*\x00":
		order = binary.LittleEndian
	case "MM\x00*":
		order = binary.BigEndian
	default:
		return 1
	}
	at := int64(order.Uint32(tiff[4:]))
	if at < 8 || at+2 > int64(len(tiff)) {
		return 1
	}
	fields := int64(order.Uint16(tiff[at:]))
	for i := range fields {
		f := at + 2 + i*12
		if f+12 > int64(len(tiff)) {
			return 1
		}
		if order.Uint16(tiff[f:]) == 0x0112 {
			if v := int(order.Uint16(tiff[f+8:])); order.Uint16(tiff[f+2:]) == 3 && v >= 1 && v <= 8 {
				return v
			}
			return 1
		}
	}
	return 1
}

// passes counts how often a JPEG is drawn over, up to one more than is
// allowed. It walks the file exactly as image/jpeg does, so neither sees a
// pass that the other doesn't.
func passes(b []byte) (n int) {
	for i := 2; n <= maxPasses; {
		at := bytes.IndexByte(b[min(i, len(b)):], 0xff)
		if at < 0 {
			return
		}
		for i += at; i < len(b) && b[i] == 0xff; i++ { // padding
		}
		if i >= len(b) {
			return
		}
		mark := b[i]
		i++
		if mark == 0 || mark >= 0xd0 && mark <= 0xd7 { // part of the pixels
			continue
		}
		if mark == 0xd9 || i+2 > len(b) {
			return
		}
		if mark == 0xda {
			n++
		}
		i += max(int(binary.BigEndian.Uint16(b[i:])), 2)
	}
	return
}
