package picture

import (
	"bufio"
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

// The most a color profile or streamed EXIF block may hold.
const (
	maxProfile = 4 << 20
	maxExif    = 1 << 20
)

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

// orientation reads the EXIF field that matters for drawing. 1 is the right
// way up, and the answer for anything unclear.
func orientation(tiff []byte) int {
	kind, value, order := field(tiff, 0, 0x0112)
	if kind == 3 {
		if v := int(order.Uint16(value)); v >= 1 && v <= 8 {
			return v
		}
	}
	return 1
}

// field finds one EXIF field in the list that starts at a place, or in the
// first list when that is 0. It gives the field's kind and its four bytes.
func field(tiff []byte, at int64, want uint16) (kind uint16, value []byte, order binary.ByteOrder) {
	if len(tiff) < 8 {
		return
	}
	switch string(tiff[:4]) {
	case "II*\x00":
		order = binary.LittleEndian
	case "MM\x00*":
		order = binary.BigEndian
	default:
		return
	}
	if at == 0 {
		at = int64(order.Uint32(tiff[4:]))
	}
	if at < 8 || at+2 > int64(len(tiff)) {
		return
	}
	fields := int64(order.Uint16(tiff[at:]))
	for i := range fields {
		f := at + 2 + i*12
		if f+12 > int64(len(tiff)) {
			return
		}
		if order.Uint16(tiff[f:]) == want {
			return order.Uint16(tiff[f+2:]), tiff[f+8 : f+12], order
		}
	}
	return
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

// exifReader reads only the EXIF block needed for orientation from a seekable
// stream, skipping pixel data and oversized metadata.
func exifReader(rs io.ReadSeeker, kind string) []byte {
	switch kind {
	case "image/jpeg":
		return jpegExifReader(rs)
	case "image/png":
		return pngExifReader(rs)
	case "image/webp":
		return webpExifReader(rs)
	}
	return nil
}

func jpegExifReader(rs io.ReadSeeker) []byte {
	if _, err := rs.Seek(2, io.SeekStart); err != nil {
		return nil
	}
	var hdr [4]byte
	for {
		if _, err := io.ReadFull(rs, hdr[:2]); err != nil || hdr[0] != 0xff {
			return nil
		}
		mark := hdr[1]
		for mark == 0xff {
			if _, err := io.ReadFull(rs, hdr[1:2]); err != nil {
				return nil
			}
			mark = hdr[1]
		}
		if mark == 0xda || mark == 0xd9 {
			return nil
		}
		if _, err := io.ReadFull(rs, hdr[2:4]); err != nil {
			return nil
		}
		n := int64(binary.BigEndian.Uint16(hdr[2:4]))
		if n < 2 {
			return nil
		}
		payload := n - 2
		if mark == 0xe1 && payload <= maxExif {
			seg := make([]byte, payload)
			if _, err := io.ReadFull(rs, seg); err != nil {
				return nil
			}
			if tiff, ok := bytes.CutPrefix(seg, []byte("Exif\x00\x00")); ok {
				return tiff
			}
			continue
		}
		if _, err := rs.Seek(payload, io.SeekCurrent); err != nil {
			return nil
		}
	}
}

func pngExifReader(rs io.ReadSeeker) []byte {
	if _, err := rs.Seek(8, io.SeekStart); err != nil {
		return nil
	}
	var hdr [8]byte
	for {
		if _, err := io.ReadFull(rs, hdr[:]); err != nil {
			return nil
		}
		n := int64(binary.BigEndian.Uint32(hdr[:4]))
		switch string(hdr[4:8]) {
		case "eXIf":
			if n <= maxExif {
				data := make([]byte, n)
				if _, err := io.ReadFull(rs, data); err != nil {
					return nil
				}
				return data
			}
		case "IEND":
			return nil
		}
		if _, err := rs.Seek(n+4, io.SeekCurrent); err != nil {
			return nil
		}
	}
}

func webpExifReader(rs io.ReadSeeker) []byte {
	if _, err := rs.Seek(12, io.SeekStart); err != nil {
		return nil
	}
	var hdr [8]byte
	for {
		if _, err := io.ReadFull(rs, hdr[:]); err != nil {
			return nil
		}
		n := int64(binary.LittleEndian.Uint32(hdr[4:8]))
		if string(hdr[:4]) == "EXIF" && n <= maxExif {
			data := make([]byte, n)
			if _, err := io.ReadFull(rs, data); err != nil {
				return nil
			}
			return bytes.TrimPrefix(data, []byte("Exif\x00\x00"))
		}
		if _, err := rs.Seek(n+n%2, io.SeekCurrent); err != nil {
			return nil
		}
	}
}

// passesReader counts how often a JPEG is drawn over, up to one more than is
// allowed, using a small fixed buffer.
func passesReader(r io.Reader) (n int) {
	br := bufio.NewReaderSize(r, 32<<10)
	if _, err := br.Discard(2); err != nil {
		return 0
	}
	var lenBuf [2]byte
	for n <= maxPasses {
		b, err := br.ReadByte()
		if err != nil {
			return n
		}
		if b != 0xff {
			continue
		}
		for b == 0xff {
			b, err = br.ReadByte()
			if err != nil {
				return n
			}
		}
		if b == 0 || b >= 0xd0 && b <= 0xd7 {
			continue
		}
		if b == 0xd9 {
			return n
		}
		if b == 0xda {
			n++
		}
		if _, err := io.ReadFull(br, lenBuf[:]); err != nil {
			return n
		}
		if segLen := max(int(binary.BigEndian.Uint16(lenBuf[:])), 2) - 2; segLen > 0 {
			if _, err := br.Discard(segLen); err != nil {
				return n
			}
		}
	}
	return n
}
