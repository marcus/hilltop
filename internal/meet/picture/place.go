package picture

import (
	"bytes"
	"encoding/binary"
	"encoding/xml"
	"errors"
	"io"
	"os"
	"slices"
	"strings"
)

// A photo often says where it was taken, and whoever sends one rarely thinks of
// that. RemovePlace takes it out of the copy that is about to go.
//
// Only the place goes. The pixels are never encoded again, and which way up the
// photo is, its colors and the time stay. A file that says no place is left
// exactly as it was, because people send pictures as working files too.
//
// Notes that are damaged might hold a place this can't see, so they go as a
// whole and only the way up is kept. For the same reason, a photo that did say
// its place loses what this can't read, such as a camera maker's own notes.
//
// What goes is written over where it lies. The file keeps its length, so what
// points into it still points at the right thing: the depth behind a portrait,
// or the short film behind a photo that moves. Only a PNG is put together again.
//
// Someone may pass on a picture from a stranger, made to keep this busy. So
// notes within notes only go so deep, and nothing is read over and over.

// RemovePlace works on a JPEG, PNG, WebP or HEIC photo, and on a film from a
// phone. It leaves any other file alone. The file at path must be a copy of
// our own. It reports whether it changed anything. After an error the file must
// not be sent.
func RemovePlace(path string) (changed bool, err error) {
	defer func() {
		if recover() != nil {
			changed, err = false, errNot
		}
	}()
	f, err := os.OpenFile(path, os.O_RDWR, 0)
	if err != nil {
		return false, err
	}
	defer func() { err = errors.Join(err, f.Close()) }()
	start := make([]byte, 12)
	if _, err := io.ReadFull(f, start); err != nil {
		return false, nil // too short to be any of them
	}
	if Type(start) == "" && !isHEIC(start) {
		return filmWithoutPlace(f, start)
	}
	info, err := f.Stat()
	if err != nil {
		return false, err
	}
	b := make([]byte, info.Size())
	if _, err := f.ReadAt(b, 0); err != nil {
		return false, err
	}
	b, changed, err = withoutPlace(b)
	if err != nil || !changed {
		return false, err
	}
	if _, err := f.WriteAt(b, 0); err != nil {
		return false, err
	}
	return true, f.Truncate(int64(len(b)))
}

// withoutPlace may write over what it is given.
func withoutPlace(b []byte) (out []byte, changed bool, err error) {
	var s sweep
	b = s.photo(b)
	if s.found {
		s = sweep{strict: true, changed: s.changed, lost: s.lost}
		b = s.photo(b)
	}
	if s.lost {
		return nil, false, errNot
	}
	return b, s.changed, nil
}

// sweep goes through a file's notes.
type sweep struct {
	found   bool // a place, or notes that may hide one
	strict  bool // there was one, so what can't be read goes too
	changed bool
	lost    bool // it can't be done
	deep    int  // how far this is into notes within notes
	spent   int  // bytes unpacked or put together so far
}

func (s *sweep) photo(b []byte) []byte {
	switch Type(b) {
	case "image/jpeg":
		s.behind(b[s.jpeg(b):])
	case "image/png":
		return s.png(b)
	case "image/webp":
		s.webp(b)
	case "image/gif":
	default:
		s.heic(b)
	}
	return b
}

func (s *sweep) fill(b []byte, with byte) {
	for i := range b {
		if b[i] != with {
			b[i] = with
			s.changed = true
		}
	}
}

// wipe leaves nothing. Every reader skips a note that is only zeros.
func (s *sweep) wipe(b []byte) { s.fill(b, 0) }

func isBlank(b []byte) bool { return len(bytes.Trim(b, "\x00 \t\r\n")) == 0 }

// together treats notes that were split up as one.
func (s *sweep) together(parts [][]byte, do func([]byte)) {
	whole := bytes.Join(parts, nil)
	do(whole)
	for _, p := range parts {
		whole = whole[copy(p, whole):]
	}
}

// MARK: JPEG

const (
	exifHead     = "Exif\x00"
	xmpHead      = "http://ns.adobe.com/xap/"
	moreXMPHead  = "http://ns.adobe.com/xmp/extension/\x00"
	irbHead      = "Photoshop 3.0\x00"
	rawProfile   = "raw profile type "
	startOfImage = "\xff\xd8\xff"
)

// What a JPEG needs to be drawn right, or to find its other pictures.
var plainNotes = []string{"JFIF\x00", "JFXX\x00", "ICC_PROFILE\x00", "MPF\x00", "urn:iso:std:iso:ts:21496", "Adobe"}

// jpeg returns where the picture ends. It looks for the next part the way
// decoders do, so it meets every note that they would.
func (s *sweep) jpeg(b []byte) int {
	var irb [][]byte
	type part struct {
		at   uint32
		data []byte
	}
	more := map[string][]part{}
	pixels := false
	i := 2
	for i < len(b) {
		at := bytes.IndexByte(b[i:], 0xff)
		if at < 0 {
			at = len(b) - i
		}
		if !pixels && s.strict {
			s.wipe(b[i : i+at]) // what a note with the wrong length leaves behind
		}
		for i += at; i < len(b) && b[i] == 0xff; i++ {
		}
		if i >= len(b) {
			break
		}
		mark := b[i]
		i++
		if mark <= 1 || mark >= 0xd0 && mark <= 0xd8 { // pixels, and marks with nothing after them
			continue
		}
		if mark == 0xd9 {
			break
		}
		if i+2 > len(b) {
			i = len(b)
			break
		}
		end := min(i+max(int(binary.BigEndian.Uint16(b[i:])), 2), len(b))
		seg := b[i+2 : end]
		i = end
		has := func(head string) bool { return bytes.HasPrefix(seg, []byte(head)) }
		switch {
		case mark == 0xda:
			pixels = true
		case mark < 0xe0 || mark > 0xef:
		case has(exifHead) && len(seg) >= 6:
			s.tiff(seg[6:])
		case has(moreXMPHead) && len(seg) >= len(moreXMPHead)+40:
			seg = seg[len(moreXMPHead):]
			id := string(seg[:32])
			more[id] = append(more[id], part{binary.BigEndian.Uint32(seg[36:]), seg[40:]})
		case has(xmpHead):
			if _, x, ok := bytes.Cut(seg, []byte{0}); ok {
				s.xmp(x)
			} else {
				s.giveUp(seg)
			}
		case has(irbHead):
			irb = append(irb, seg[len(irbHead):])
		case slices.ContainsFunc(plainNotes, has):
		case s.strict:
			s.wipe(seg)
		}
	}
	if len(irb) > 0 {
		s.together(irb, s.photoshop)
	}
	for _, parts := range more {
		slices.SortStableFunc(parts, func(a, b part) int { return int(int64(a.at) - int64(b.at)) })
		var all [][]byte
		for _, p := range parts {
			all = append(all, p.data)
		}
		s.together(all, s.xmp)
	}
	return i
}

// behind goes through what follows a photo: another size of it, its depth, or
// a short film. Each has notes of its own.
func (s *sweep) behind(b []byte) {
	const none = 1 << 62
	find := func(from int, what string, before int) int {
		if at := bytes.Index(b[min(from, len(b)):], []byte(what)); at >= 0 {
			return from + at - before
		}
		return none
	}
	photo, film := -1, -1
	for i := 0; i < len(b); {
		if photo < i {
			photo = find(i, startOfImage, 0)
		}
		if film < i {
			film = find(i+4, "ftyp", 4)
		}
		next := min(photo, film, len(b))
		if s.strict {
			s.wipe(b[i:next])
		}
		if i = next; i == film {
			i += max(s.film(b[i:]), 8)
		} else if i == photo {
			i += s.jpeg(b[i:])
		}
	}
}

// giveUp is for notes that can't be read with certainty.
func (s *sweep) giveUp(b []byte) {
	s.found = true
	s.wipe(b)
}

// MARK: EXIF

type piece struct{ at, end int }

// What comes with a position and isn't one: the version, the satellites, how good the signal was and when.
var noPosition = []uint16{0, 7, 8, 9, 10, 11, 18, 29, 30, 31}

// How many bytes one value takes, by its type.
var valueSize = map[uint16]int{1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8, 13: 4, 129: 1}

func (s *sweep) tiff(t []byte) {
	s.deep++
	defer func() { s.deep-- }()
	// A small copy within the notes may have notes too, but nothing sensible goes deeper.
	if isBlank(t) || s.deep <= 2 && s.readTIFF(t) {
		return
	}
	s.onlyTurn(t, orientation(t))
}

// onlyTurn keeps which way up the photo is, and nothing else.
func (s *sweep) onlyTurn(t []byte, turn int) {
	s.found, s.changed = true, true
	clear(t)
	note := append([]byte("MM\x00*\x00\x00\x00\x08\x00\x01\x01\x12\x00\x03\x00\x00\x00\x01\x00"), byte(turn), 0, 0)
	if len(t) >= len(note) {
		copy(t, note)
	}
}

// readTIFF takes the place out. It changes nothing and returns false when the
// notes can't be read with certainty.
func (s *sweep) readTIFF(t []byte) bool {
	var order binary.ByteOrder
	switch {
	case len(t) < 8:
		return false
	case string(t[:4]) == "II*\x00":
		order = binary.LittleEndian
	case string(t[:4]) == "MM\x00*":
		order = binary.BigEndian
	default:
		return false
	}
	inside := func(at, n int) bool { return at >= 0 && n >= 0 && n <= len(t)-at }
	// table says how many entries start at a place. Each takes 12 bytes.
	table := func(at int) (n int, ok bool) {
		if at < 8 || !inside(at, 2) {
			return 0, false
		}
		n = int(order.Uint16(t[at:]))
		return n, inside(at+2, n*12)
	}
	value := func(entry int) (v piece, ok bool) {
		size := valueSize[order.Uint16(t[entry+2:])]
		n := int(order.Uint32(t[entry+4:]))
		if size == 0 || n > len(t) {
			return v, false
		}
		at := entry + 8
		if n*size > 4 {
			at = int(order.Uint32(t[at:]))
		}
		return piece{at, at + n*size}, inside(at, n*size)
	}
	// pointers are the places an entry leads to.
	pointers := func(entry int) (out []int, ok bool) {
		v, ok := value(entry)
		if kind := order.Uint16(t[entry+2:]); !ok || kind != 4 && kind != 13 || v.end-v.at > 400 {
			return nil, false
		}
		for ; v.at+4 <= v.end; v.at += 4 {
			out = append(out, int(order.Uint32(t[v.at:])))
		}
		return out, len(out) > 0
	}

	first := int(order.Uint32(t[4:]))
	var gone, kept []piece
	cut := map[int][]int{} // the entries to take out of each table
	seen := map[int]bool{0: true}
	// Tables that no other follows. Some writers leave an odd number behind them, and some leave none.
	alone := map[int]bool{}
	after := func(at, n int) int { // where a table ends
		if at += 2 + n*12; alone[at-2-n*12] {
			return at
		}
		return min(at+4, len(t))
	}
	var inner []func() // notes of another kind within these
	for next, total := []int{first}, 0; len(next) > 0; {
		at := next[0]
		if next = next[1:]; seen[at] {
			continue
		}
		seen[at] = true
		n, ok := table(at)
		if total += n + 1; !ok || total > 5000 {
			return false
		}
		end := after(at, n)
		kept = append(kept, piece{at, end})
		if end == at+2+n*12+4 {
			if to := int(order.Uint32(t[end-4:])); to < len(t) { // otherwise there is nothing to read
				next = append(next, to)
			}
		}
		small := piece{}
		for i := range n {
			entry := at + 2 + i*12
			v, readable := value(entry)
			switch tag := order.Uint16(t[entry:]); tag {
			case 0x8825: // where it was taken
				to, ok := pointers(entry)
				if !ok {
					return false
				}
				if to[0] == 0 {
					continue
				}
				g, ok := table(to[0])
				if total += g; !ok || total > 5000 {
					return false
				}
				says, its := false, []piece{{to[0], to[0] + 2 + g*12}}
				for j := range g {
					e := to[0] + 2 + j*12
					w, ok := value(e)
					if !ok {
						return false
					}
					says = says || !slices.Contains(noPosition, order.Uint16(t[e:]))
					if w.at != e+8 {
						its = append(its, w)
					}
				}
				if !says {
					kept = append(kept, its...)
					continue
				}
				gone, cut[at] = append(gone, its...), append(cut[at], i)
			case 0x8769, 0xa005, 0x014a: // more tables
				to, ok := pointers(entry)
				if tag == 0xa005 { // it holds two codes, and editors often break it
					if !ok {
						continue
					} else if _, ok := table(to[0]); !ok {
						continue
					}
				}
				if !ok {
					return false
				}
				next = append(next, to...)
				alone[to[0]] = tag != 0x014a
			case 0x927c: // the camera maker's own, in a form only they know
				if s.strict && !(readable && bytes.HasPrefix(t[v.at:v.end], []byte("Apple iOS\x00"))) {
					if readable && v.at != entry+8 {
						gone = append(gone, v)
					}
					cut[at] = append(cut[at], i)
					continue
				}
			case 0x02bc, 0x83bb, 0x8649:
				if !readable {
					return false
				}
				read := map[uint16]func([]byte){0x02bc: s.xmp, 0x83bb: s.iptc, 0x8649: s.photoshop}[tag]
				inner = append(inner, func() { read(t[v.at:v.end]) })
			case 0x0201, 0x0202: // a small copy of the photo, with notes of its own
				to, ok := pointers(entry)
				if !ok {
					return false
				}
				if tag == 0x0201 {
					small.at = to[0]
				} else {
					small.end = to[0]
				}
			}
			if readable && v.at != entry+8 {
				kept = append(kept, v)
			}
		}
		if small.end = min(small.end+small.at, len(t)); small.at > 0 && small.end > small.at && bytes.HasPrefix(t[small.at:small.end], []byte(startOfImage)) {
			kept = append(kept, small)
			inner = append(inner, func() { s.jpeg(t[small.at:small.end]) })
		}
	}
	all := 0
	for _, p := range slices.Concat(gone, kept) {
		if all += p.end - p.at; all > 2*len(t) { // the same bytes over and over
			return false
		}
	}
	// Writing over the place must not touch anything else.
	for _, g := range gone {
		for _, k := range kept {
			if g.at < k.end && k.at < g.end {
				return false
			}
		}
	}

	for _, do := range inner {
		do()
	}
	if len(cut) == 0 {
		return true
	}
	s.found, s.changed = true, true
	if n, _ := table(first); n == len(cut[first]) { // nothing would be left to start from
		s.onlyTurn(t, 1)
		return true
	}
	for _, g := range gone {
		clear(t[g.at:g.end])
	}
	for at, out := range cut {
		n, _ := table(at)
		rest := after(at, n)
		to := at + 2
		for i := range n {
			if !slices.Contains(out, i) {
				to += copy(t[to:], t[at+2+i*12:][:12])
			}
		}
		to += copy(t[to:], t[at+2+n*12:rest])
		clear(t[to:rest])
		order.PutUint16(t[at:], uint16(n-len(out)))
	}
	return true
}

// MARK: XMP

// The names for a place, by the vocabulary they belong to. A file that doesn't
// say which vocabulary it means is taken to mean the usual one.
var placeNames = map[string]string{
	"http://ns.adobe.com/photoshop/1.0/":           "City State Country",
	"http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/":  "Location CountryCode",
	"http://iptc.org/std/Iptc4xmpExt/2008-02-29/":  "LocationCreated LocationShown City CountryCode CountryName ProvinceState Sublocation WorldRegion LocationName LocationId",
	"http://ns.adobe.com/xmp/1.0/DynamicMedia/":    "shotLocation",
	"http://ns.iview-multimedia.com/mediapro/1.0/": "Location City State Country",
	"http://ns.microsoft.com/expressionmedia/1.0/": "Location City State Country",
	"http://www.w3.org/2003/01/geo/wgs84_pos#":     "lat long alt location",
	"photoshop":    "City State Country",
	"Iptc4xmpCore": "Location CountryCode",
	"Iptc4xmpExt":  "LocationCreated LocationShown City CountryCode CountryName ProvinceState Sublocation WorldRegion LocationName LocationId",
	"xmpDM":        "shotLocation",
	"geo":          "lat long alt location",
}

func saysPlace(n xml.Name) bool {
	// Cameras, phones and drones each have their own GPSLatitude.
	name := strings.ToLower(n.Local)
	return strings.HasPrefix(name, "gps") || isPosition(name) || slices.Contains(strings.Fields(placeNames[n.Space]), n.Local)
}

func isPosition(name string) bool {
	return strings.HasSuffix(name, "latitude") || strings.HasSuffix(name, "longitude")
}

func (s *sweep) xmp(x []byte) {
	if isBlank(x) {
		return
	}
	places, ok := placesInXMP(bytes.TrimRight(x, "\x00"))
	if !ok {
		places = []piece{{0, len(x)}}
	}
	for _, p := range places {
		s.found = true
		s.fill(x[p.at:p.end], ' ')
	}
}

// placesInXMP finds whole elements and single attributes. Spaces in their stead
// leave the rest as it was.
func placesInXMP(x []byte) (out []piece, ok bool) {
	// The reader holds on to a tag's attributes and to every open element.
	const most, deepest = 5000, 500
	equals := 0
	for _, c := range x {
		if c == '<' {
			equals = 0
		} else if c == '=' {
			if equals++; equals > most {
				return nil, false
			}
		}
	}
	d := xml.NewDecoder(bytes.NewReader(x))
	deep, in, from, says := 0, 0, 0, false
	for {
		at := int(d.InputOffset())
		token, err := d.Token()
		if err == io.EOF {
			return out, true
		}
		if err != nil {
			return nil, false
		}
		end := int(d.InputOffset())
		switch token := token.(type) {
		case xml.StartElement:
			if deep++; deep > deepest || len(out) > most {
				return nil, false
			}
			if in == 0 && saysPlace(token.Name) {
				in, from, says = deep, at, false
			}
			attrs, ok := attributes(x[at:end])
			if !ok || len(attrs) != len(token.Attr) {
				return nil, false
			}
			for i, a := range token.Attr {
				if in > 0 {
					says = says || a.Name.Space != "xmlns" && a.Name.Local != "xmlns" && a.Name.Local != "parseType" && a.Name.Local != "lang" && strings.TrimSpace(a.Value) != ""
				} else if saysPlace(a.Name) && strings.TrimSpace(a.Value) != "" {
					out = append(out, piece{at + attrs[i].at, at + attrs[i].end})
				}
			}
		case xml.CharData:
			words := len(bytes.Trim(token, "\ufeff \t\r\n")) > 0
			if words && deep == 0 {
				return nil, false // not XML at all
			}
			says = says || words
		case xml.EndElement:
			if in == deep {
				if says {
					out = append(out, piece{from, end})
				}
				in = 0
			}
			deep--
		}
	}
}

// attributes finds where each one is in a tag that is known to be well formed.
func attributes(tag []byte) (out []piece, ok bool) {
	const space = " \t\r\n"
	i := bytes.IndexAny(tag, space+">")
	for i >= 0 && i < len(tag) {
		if strings.IndexByte(space, tag[i]) >= 0 {
			i++
			continue
		}
		if tag[i] == '/' || tag[i] == '>' {
			return out, true
		}
		open := bytes.IndexAny(tag[i:], `"'`)
		if open < 0 {
			return nil, false
		}
		open += i
		shut := bytes.IndexByte(tag[open+1:], tag[open])
		if shut < 0 {
			return nil, false
		}
		end := open + 1 + shut + 1
		out = append(out, piece{i, end})
		i = end
	}
	return nil, false
}

// MARK: IPTC

// The place among a newspaper's notes: what the picture is of, its city, the
// part of it, the state, and the country by code and by name.
var iptcPlace = []byte{26, 27, 90, 92, 95, 100, 101}

// photoshop goes through the blocks that Photoshop and others keep.
func (s *sweep) photoshop(d []byte) {
	for i, end := 0, len(bytes.TrimRight(d, "\x00 \t\r\n")); i < end; {
		if i+12 > len(d) || !slices.Contains([]string{"8BIM", "MeSa", "AgHg", "PHUT", "DCSR"}, string(d[i:i+4])) {
			s.giveUp(d)
			return
		}
		at := i + 6 + (int(d[i+6])+2)&^1 // past its name
		if at+4 > len(d) || int(binary.BigEndian.Uint32(d[at:])) > len(d)-at-4 {
			s.giveUp(d)
			return
		}
		end := at + 4 + int(binary.BigEndian.Uint32(d[at:]))
		data := d[at+4 : end]
		switch binary.BigEndian.Uint16(d[i+4:]) {
		case 0x0404:
			s.iptc(data)
		case 0x0422, 0x0423:
			s.tiff(bytes.TrimPrefix(data, []byte("Exif\x00\x00")))
		case 0x0424:
			s.xmp(data)
		}
		i = end + (end-at)%2
	}
}

func (s *sweep) iptc(d []byte) {
	to, gone := 0, false // what stays moves up to here
	for i, end := 0, len(bytes.TrimRight(d, "\x00 \t\r\n")); i < end; {
		if d[i] != 0x1c || i+5 > len(d) {
			s.giveUp(d)
			return
		}
		size, from := int(binary.BigEndian.Uint16(d[i+3:])), i+5
		if long := size &^ 0x8000; size >= 0x8000 { // the size is written after this
			if size = 0; long > 4 || from+long > len(d) {
				s.giveUp(d)
				return
			}
			for _, x := range d[from : from+long] {
				size = size<<8 | int(x)
			}
			from += long
		}
		if size > len(d)-from {
			s.giveUp(d)
			return
		}
		if d[i+1] == 2 && slices.Contains(iptcPlace, d[i+2]) && !isBlank(d[from:from+size]) {
			gone = true
		} else if gone {
			to += copy(d[to:], d[i:from+size])
		} else {
			to = from + size
		}
		i = from + size
	}
	if gone {
		s.found, s.changed = true, true
		clear(d[to:])
	}
}
