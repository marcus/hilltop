package picture

import (
	"bytes"
	"compress/zlib"
	"encoding/binary"
	"encoding/hex"
	"hash/crc32"
	"io"
	"os"
	"slices"
	"strings"
)

// MARK: PNG

// What a PNG has for drawing it, showing it at the right size and dating it.
var pngParts = strings.Fields("IHDR PLTE IDAT IEND tRNS cHRM gAMA iCCP sBIT sRGB cICP mDCV cLLI bKGD hIST pHYs sPLT tIME acTL fcTL fdAT")

// png puts the file together again, because its notes may be compressed and
// each has a checksum. Nothing in a PNG points at anything else.
func (s *sweep) png(b []byte) []byte {
	out := [][]byte{b[:8]}
	before := s.changed
	s.changed = false
	for i := 8; i < len(b); {
		n := -1
		if i+12 <= len(b) {
			n = int(binary.BigEndian.Uint32(b[i:]))
		}
		if n < 0 || n > len(b)-i-12 { // it breaks off here
			if rest := b[i:]; len(rest) >= 8 && slices.Contains(pngParts, string(rest[4:8])) {
				out = append(out, rest)
			} else {
				s.found, s.changed = true, true
			}
			break
		}
		whole, kind, data := b[i:i+12+n], string(b[i+4:i+8]), b[i+8:i+8+n]
		i += 12 + n
		soFar := s.changed
		s.changed = false
		switch {
		case kind == "eXIf":
			s.tiff(bytes.TrimPrefix(data, []byte("Exif\x00\x00")))
		case kind == "tEXt" || kind == "zTXt" || kind == "iTXt":
			data = s.pngText(kind, data)
		case s.strict && !slices.Contains(pngParts, kind):
			data, s.changed = nil, true
		}
		if s.changed && data != nil {
			whole = binary.BigEndian.AppendUint32(nil, uint32(len(data)))
			whole = append(append(whole, kind...), data...)
			whole = binary.BigEndian.AppendUint32(whole, crc32.ChecksumIEEE(whole[4:]))
		}
		if data != nil {
			out = append(out, whole)
		}
		s.changed = s.changed || soFar
		if kind == "IEND" {
			if s.strict && i < len(b) {
				s.changed = true
			} else {
				out = append(out, b[i:])
			}
			break
		}
	}
	if s.changed {
		b = bytes.Join(out, nil)
	}
	s.changed = s.changed || before
	return b
}

// pngText returns what is left of a text, or nil.
func (s *sweep) pngText(kind string, data []byte) []byte {
	drop := func() []byte { s.found, s.changed = true, true; return nil }
	head, text, ok := bytes.Cut(data, []byte{0})
	if !ok {
		return drop()
	}
	key, packed := string(head), kind == "zTXt"
	switch kind {
	case "zTXt":
		if len(text) < 1 {
			return drop()
		}
		text = text[1:]
	case "iTXt": // whether it is packed, how, its language and its name in that
		if len(text) < 2 {
			return drop()
		}
		packed = text[0] != 0
		for skip, i := 2, 0; i < 2; i++ {
			end := bytes.IndexByte(text[skip:], 0)
			if end < 0 {
				return drop()
			}
			if skip += end + 1; i == 1 {
				text = text[skip:]
			}
		}
	}
	head = data[:len(data)-len(text)]
	name := strings.ToLower(key)
	raw := strings.HasPrefix(name, rawProfile)
	switch last := name[strings.LastIndexByte(name, ':')+1:]; {
	case strings.Contains(name, "gps") || isPosition(name) || slices.Contains(strings.Fields("location sublocation city state country"), last):
		if isBlank(text) {
			return data
		}
		return drop()
	case key != "XML:com.adobe.xmp" && !raw:
		return data
	}
	if packed {
		z, err := zlib.NewReader(bytes.NewReader(text))
		if err != nil {
			return drop()
		}
		text, err = io.ReadAll(io.LimitReader(z, int64(maxNotes-s.spent+1)))
		if s.spent += len(text); err != nil || s.spent > maxNotes {
			return drop()
		}
	}
	if !raw {
		s.xmp(text)
	} else if !s.raw(strings.TrimPrefix(name, rawProfile), text) {
		return drop()
	}
	if !s.changed {
		return data
	}
	if packed {
		var buf bytes.Buffer
		z := zlib.NewWriter(&buf)
		z.Write(text)
		z.Close()
		text = buf.Bytes()
	}
	return slices.Concat(head, text)
}

// The most that all packed notes in a file may hold.
const maxNotes = 16 << 20

// raw reads notes of other kinds that ImageMagick writes into a PNG: a line
// with the kind, a line with the length, then pairs of digits.
func (s *sweep) raw(kind string, text []byte) bool {
	if strings.HasPrefix(kind, "icc") || kind == "icm" {
		return true
	}
	lines := bytes.SplitN(bytes.TrimLeft(text, "\n"), []byte("\n"), 3)
	if len(lines) < 3 {
		return false
	}
	isDigit := func(c byte) bool { return c != '\n' && c != '\r' && c != ' ' }
	var digits []byte
	for _, c := range lines[2] {
		if isDigit(c) {
			digits = append(digits, c)
		}
	}
	b := make([]byte, len(digits)/2)
	if _, err := hex.Decode(b, digits); err != nil {
		return false
	}
	_, x, isXMP := bytes.Cut(b, []byte{0})
	switch {
	case bytes.HasPrefix(b, []byte(exifHead)) && len(b) >= 6:
		s.tiff(b[6:])
	case isXMP && bytes.HasPrefix(b, []byte(xmpHead)):
		s.xmp(x)
	case kind == "exif" || kind == "app1":
		s.tiff(b)
	case kind == "xmp":
		s.xmp(b)
	case bytes.HasPrefix(b, []byte(irbHead)):
		s.photoshop(b[len(irbHead):])
	case bytes.HasPrefix(b, []byte("8BIM")):
		s.photoshop(b)
	case kind == "iptc":
		s.iptc(b)
	default:
		return !s.strict
	}
	if s.changed {
		hex.Encode(digits, b)
		for i, c := range lines[2] {
			if isDigit(c) {
				lines[2][i], digits = digits[0], digits[1:]
			}
		}
	}
	return true
}

// MARK: WebP

func (s *sweep) webp(b []byte) {
	for i := 12; i+8 <= len(b); {
		n := min(int(binary.LittleEndian.Uint32(b[i+4:])), len(b)-i-8)
		data := b[i+8 : i+8+n]
		switch string(b[i : i+4]) {
		case "EXIF":
			s.tiff(bytes.TrimPrefix(data, []byte("Exif\x00\x00")))
		case "XMP ":
			s.xmp(data)
		case "VP8 ", "VP8L", "VP8X", "ANIM", "ANMF", "ALPH", "ICCP":
		default:
			if s.strict {
				s.wipe(data)
			}
		}
		i += 8 + n + n%2
	}
}

// MARK: HEIC and films, which are made of boxes within boxes

// boxes calls each for every box, and returns where they stop making sense.
func boxes(b []byte, each func(kind, body []byte)) int {
	i := 0
	for i+8 <= len(b) {
		n, head := int(binary.BigEndian.Uint32(b[i:])), 8
		if n == 0 {
			n = len(b) - i
		} else if n == 1 && i+16 <= len(b) {
			n, head = int(binary.BigEndian.Uint64(b[i+8:])), 16
		}
		if n < head || n > len(b)-i {
			break
		}
		each(b[i+4:i+8], b[i+head:i+n])
		i += n
	}
	return i
}

func isHEIC(start []byte) bool {
	return len(start) >= 12 && string(start[4:8]) == "ftyp" && slices.Contains(strings.Fields("heic heix heim heis hevc hevx mif1 msf1 avif avis"), string(start[8:12]))
}

// fields reads numbers of any width, one after the other.
type fields struct {
	b   []byte
	bad bool
}

func (f *fields) next(width int) int {
	if width > len(f.b) || width > 8 {
		f.bad = true
		return 0
	}
	n := 0
	for _, x := range f.b[:width] {
		n = n<<8 | int(x)
	}
	f.b = f.b[width:]
	if n < 0 {
		f.bad = true
	}
	return n
}

func (f *fields) skip(n int) {
	f.bad = f.bad || n > len(f.b)
	f.b = f.b[min(n, len(f.b)):]
}

// heic finds the notes through two lists: what each item is, and where it lies.
func (s *sweep) heic(b []byte) {
	boxes(b, func(kind, meta []byte) {
		if string(kind) == "mpvd" { // the film of a photo that moves
			s.film(meta)
		}
		if string(kind) != "meta" || len(meta) < 4 {
			return
		}
		var info, places, data []byte
		boxes(meta[4:], func(kind, body []byte) {
			switch string(kind) {
			case "iinf":
				info = body
			case "iloc":
				places = body
			case "idat":
				data = body
			}
		})
		if len(info) < 6 || len(places) < 6 {
			return
		}
		read := map[int]func([]byte){}
		skip := 6
		if info[0] > 0 {
			skip = 8
		}
		boxes(info[min(skip, len(info)):], func(_, item []byte) {
			if len(item) < 4 || item[0] < 2 {
				return
			}
			f := fields{b: item[4:]}
			id := f.next(int(item[0]-1) * 2)
			f.next(2)
			if f.bad || len(f.b) < 4 {
				return
			}
			switch {
			case string(f.b[:4]) == "Exif":
				read[id] = func(d []byte) {
					if len(d) < 4 || int(binary.BigEndian.Uint32(d)) > len(d)-4 {
						s.giveUp(d)
						return
					}
					s.tiff(d[4+binary.BigEndian.Uint32(d):])
				}
			case string(f.b[:4]) == "mime" && bytes.Contains(f.b, []byte("application/rdf+xml")):
				read[id] = s.xmp
			}
		})

		version := places[0]
		f := fields{b: places[4:]}
		sizes := f.next(2)
		wide := 2
		if version >= 2 {
			wide = 4
		}
		for range f.next(wide) {
			id, from := f.next(wide), 0
			if version > 0 {
				from = f.next(2) & 15
			}
			f.next(2)
			base, count := f.next(sizes>>4&15), f.next(2)
			do, index := read[id], 0
			if version > 0 {
				index = sizes & 15
			}
			if do == nil || from > 1 {
				if f.skip(count * (index + sizes>>12 + sizes>>8&15)); f.bad {
					return
				}
				continue
			}
			var parts [][]byte
			for range count {
				f.next(index)
				at, n := base+f.next(sizes>>12), f.next(sizes>>8&15)
				in := b
				if from == 1 {
					in = data
				}
				if f.bad || at < 0 || at > len(in) {
					break
				}
				if n == 0 || n > len(in)-at { // all of it, or as much as there is
					n = len(in) - at
				}
				if s.spent += n + 1; s.spent > len(b) { // more than there is
					s.lost = true
					return
				}
				parts = append(parts, in[at:at+n])
			}
			if f.bad {
				return
			}
			s.together(parts, do)
		}
	})
}

// film takes out the place that a phone writes into what it records. A drone
// or an action camera may write one for every second, beside the picture and
// sound in a form of its own, and that stays.
func (s *sweep) film(b []byte) int {
	s.deep++
	defer func() { s.deep-- }()
	drop := func(kind, body []byte) {
		s.found, s.changed = true, true
		copy(kind, "free")
		clear(body)
	}
	return boxes(b, func(kind, body []byte) {
		switch string(kind) {
		case "moov", "trak", "udta":
			if s.deep < 5 {
				s.film(body)
			}
		case "\xa9xyz", "loci":
			drop(kind, body)
		case "XMP_":
			s.xmp(body)
		case "uuid":
			if bytes.HasPrefix(body, []byte("\xbe\x7a\xcf\xcb\x97\xa9\x42\xe8\x9c\x71\x99\x94\x91\xe3\xaf\xac")) {
				s.xmp(body[16:])
			}
		case "meta":
			if len(body) >= 8 && string(body[4:8]) != "hdlr" {
				body = body[4:]
			}
			place := map[string]bool{"\xa9xyz": true}
			boxes(body, func(kind, body []byte) {
				switch string(kind) {
				case "keys":
					if len(body) < 8 {
						return
					}
					n := uint32(0)
					boxes(body[8:], func(_, name []byte) {
						n++
						if bytes.Contains(bytes.ToLower(name), []byte("location")) {
							place[string(binary.BigEndian.AppendUint32(nil, n))] = true
						}
					})
				case "ilst":
					boxes(body, func(kind, body []byte) {
						if place[string(kind)] {
							drop(kind, body)
						}
					})
				}
			})
		}
	})
}

// filmWithoutPlace reads only the small part of a film that has its notes.
func filmWithoutPlace(f *os.File, start []byte) (changed bool, err error) {
	if !slices.Contains(strings.Fields("ftyp moov mdat wide free skip"), string(start[4:8])) {
		return false, nil
	}
	info, err := f.Stat()
	if err != nil {
		return false, err
	}
	for at := int64(0); at+8 <= info.Size(); {
		head := make([]byte, 16)
		if n, err := f.ReadAt(head, at); err != nil && (err != io.EOF || n < 8) {
			return changed, err
		}
		n := int64(binary.BigEndian.Uint32(head))
		if n == 0 {
			n = info.Size() - at
		} else if n == 1 {
			n = int64(binary.BigEndian.Uint64(head[8:]))
		}
		if n < 8 || n > info.Size()-at {
			break
		}
		if slices.Contains([]string{"moov", "meta", "udta", "uuid"}, string(head[4:8])) && n <= 64<<20 {
			b := make([]byte, n)
			if _, err := f.ReadAt(b, at); err != nil {
				return changed, err
			}
			var s sweep
			if s.film(b); s.changed {
				if _, err := f.WriteAt(b, at); err != nil {
					return changed, err
				}
				changed = true
			}
		}
		at += n
	}
	return changed, nil
}
