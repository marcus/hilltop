package picture

import (
	"bytes"
	"compress/zlib"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"hash/crc32"
	"image"
	"io"
	"math/rand"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"
)

// Every made-up place below is in Elmwood, so a trace of it is easy to find.
const (
	here   = "Elmwood"
	taken  = "2026:07:04 10:11:12"
	camera = "Pixelbox 3"
)

type field struct {
	id, kind uint16
	data     []byte
	table    []field
	led      bool // the entry only says where the data is
	bare     bool // nothing behind the inner table, as some programs write it
}

// asTIFF lays out notes the way a camera does: tables that follow one another,
// with what doesn't fit in them behind each.
func asTIFF(order binary.AppendByteOrder, tables ...[]field) []byte {
	out := []byte("MM\x00*")
	if order == binary.AppendByteOrder(binary.LittleEndian) {
		out = []byte("II*\x00")
	}
	put := order.(binary.ByteOrder)
	var lay func(table []field, behind int) int
	lay = func(table []field, behind int) int {
		at := len(out)
		out = append(out, make([]byte, 2+len(table)*12+behind)...)
		put.PutUint16(out[at:], uint16(len(table)))
		for i, x := range table {
			e := at + 2 + i*12
			put.PutUint16(out[e:], x.id)
			put.PutUint16(out[e+2:], x.kind)
			size := max(valueSize[x.kind], 1)
			put.PutUint32(out[e+4:], uint32(len(x.data)/size))
			switch {
			case x.table != nil:
				put.PutUint32(out[e+4:], 1)
				behind := 4
				if x.bare {
					behind = 0
				}
				to := lay(x.table, behind)
				put.PutUint32(out[e+8:], uint32(to))
			case len(x.data) <= 4:
				copy(out[e+8:], x.data)
			default:
				if x.led {
					put.PutUint32(out[e+4:], 1)
				}
				put.PutUint32(out[e+8:], uint32(len(out)))
				out = append(out, x.data...)
				if len(out)%2 == 1 {
					out = append(out, 0)
				}
			}
		}
		return at
	}
	link := len(out)
	out = append(out, 0, 0, 0, 0)
	for _, table := range tables {
		at := lay(table, 4)
		put.PutUint32(out[link:], uint32(at))
		link = at + 2 + len(table)*12
	}
	return out
}

func words(id uint16, s string) field { return field{id: id, kind: 2, data: []byte(s + "\x00")} }

// gps is a position whose numbers spell the place.
var gps = []field{
	{id: 0, kind: 1, data: []byte{2, 3, 0, 0}},
	words(1, "N"),
	{id: 2, kind: 5, data: []byte(here + "." + here + "." + here + ".")},
}

// shot is what a camera writes: turned on its side, with the time.
func shot(order binary.AppendByteOrder, more ...field) []byte {
	turn := field{id: 0x0112, kind: 3, data: order.AppendUint16(nil, 6)}
	return asTIFF(order, append([]field{turn, words(0x0110, camera), {id: 0x8769, kind: 4, table: []field{words(0x9003, taken)}}}, more...))
}

func where(table []field) field { return field{id: 0x8825, kind: 4, table: table} }

func app1(tiff []byte) []byte { return segment(0xe1, append([]byte("Exif\x00\x00"), tiff...)) }

func packet(inside string) []byte {
	return []byte(`<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">` + inside + `</rdf:RDF></x:xmpmeta><?xpacket end="w"?>`)
}

const spaces = ` rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:exif="http://ns.adobe.com/exif/1.0/" xmlns:ps="http://ns.adobe.com/photoshop/1.0/" xmlns:core="http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/" xmlns:ext="http://iptc.org/std/Iptc4xmpExt/2008-02-29/" xmlns:drone="http://www.dji.com/drone-dji/1.0/"`

func xmpWith(attrs, elements string) []byte {
	return packet(`<rdf:Description` + spaces + ` xmp:CreateDate="` + taken + `" ` + attrs + `><xmp:CreatorTool>` + camera + `</xmp:CreatorTool>` + elements + `</rdf:Description>`)
}

func xmpSegment(x []byte) []byte {
	return segment(0xe1, append([]byte("http://ns.adobe.com/xap/1.0/\x00"), x...))
}

func irb(id uint16, data []byte) []byte {
	out := binary.BigEndian.AppendUint16([]byte("8BIM"), id)
	out = binary.BigEndian.AppendUint32(append(out, 0, 0), uint32(len(data)))
	if out = append(out, data...); len(data)%2 == 1 {
		out = append(out, 0)
	}
	return out
}

func iptc(sets ...string) (out []byte) {
	for _, s := range sets {
		out = append(out, 0x1c, 2, s[0], 0, byte(len(s)-1))
		out = append(out, s[1:]...)
	}
	return out
}

func photoshop(d []byte) []byte { return segment(0xed, append([]byte("Photoshop 3.0\x00"), d...)) }

func iccSegment() []byte {
	return segment(0xe2, append([]byte("ICC_PROFILE\x00\x01\x01"), displayP3()...))
}

func chunk(kind string, data []byte) []byte {
	out := binary.BigEndian.AppendUint32(nil, uint32(len(data)))
	out = append(append(out, kind...), data...)
	return binary.BigEndian.AppendUint32(out, crc32.ChecksumIEEE(out[4:]))
}

// pngWith puts chunks right after the first one.
func pngWith(chunks ...[]byte) []byte {
	p := asPNG(corners(60, 40))
	return slices.Concat(p[:33], slices.Concat(chunks...), p[33:])
}

func squeeze(b []byte) []byte {
	var out bytes.Buffer
	z := zlib.NewWriter(&out)
	z.Write(b)
	z.Close()
	return out.Bytes()
}

func rawText(kind string, b []byte) []byte {
	h := hex.EncodeToString(b)
	out := fmt.Sprintf("\n%s\n%8d\n", kind, len(b))
	for ; len(h) > 72; h = h[72:] {
		out += h[:72] + "\n"
	}
	return []byte(out + h + "\n")
}

func webpWith(chunks ...[]byte) []byte {
	tiny, _ := base64.StdEncoding.DecodeString("UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==")
	body := slices.Concat(chunk4("VP8X", []byte{0x0c, 0, 0, 0, 0, 0, 0, 0, 0, 0}), tiny[12:], slices.Concat(chunks...))
	return slices.Concat([]byte("RIFF"), binary.LittleEndian.AppendUint32(nil, uint32(len(body)+4)), []byte("WEBP"), body)
}

func chunk4(kind string, data []byte) []byte {
	out := append([]byte(kind), binary.LittleEndian.AppendUint32(nil, uint32(len(data)))...)
	if out = append(out, data...); len(data)%2 == 1 {
		out = append(out, 0)
	}
	return out
}

func box(kind string, parts ...[]byte) []byte {
	body := slices.Concat(parts...)
	return slices.Concat(binary.BigEndian.AppendUint32(nil, uint32(len(body)+8)), []byte(kind), body)
}

// heicWith has no picture in it, only the two lists and what they lead to.
func heicWith(tiff, xmp []byte) []byte {
	exif := append([]byte("\x00\x00\x00\x06Exif\x00\x00"), tiff...)
	var meta []byte
	lay := func(at int) []byte {
		place := func(id byte, at, n int) []byte {
			out := []byte{0, id, 0, 0, 0, 1}
			return binary.BigEndian.AppendUint32(binary.BigEndian.AppendUint32(out, uint32(at)), uint32(n))
		}
		return slices.Concat(box("ftyp", []byte("heic\x00\x00\x00\x00mif1")), box("meta", make([]byte, 4),
			box("iinf", []byte{0, 0, 0, 0, 0, 2}, box("infe", []byte("\x02\x00\x00\x00\x00\x01\x00\x00Exif\x00")), box("infe", []byte("\x02\x00\x00\x00\x00\x02\x00\x00mime\x00application/rdf+xml\x00"))),
			box("iloc", []byte{0, 0, 0, 0, 0x44, 0, 0, 2}, place(1, at, len(exif)), place(2, at+len(exif), len(xmp)))))
	}
	meta = lay(0)
	return slices.Concat(lay(len(meta)+8), box("mdat", exif, xmp))
}

// clean runs the real thing on a file of its own.
func clean(t *testing.T, b []byte) (out []byte, changed bool) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "draft")
	if err := os.WriteFile(path, b, 0600); err != nil {
		t.Fatal(err)
	}
	changed, err := RemovePlace(path)
	if err != nil {
		t.Fatal(err)
	}
	if out, err = os.ReadFile(path); err != nil {
		t.Fatal(err)
	}
	if changed == bytes.Equal(out, b) {
		t.Errorf("changed: %v, but that isn't so", changed)
	}
	return out, changed
}

// traces looks for the place everywhere, also in what is packed or spelled out.
func traces(b []byte) bool {
	all := bytes.Clone(b)
	if Type(b) == "image/png" {
		for i := 8; i+12 <= len(b); {
			n := int(binary.BigEndian.Uint32(b[i:]))
			data := b[i+8 : i+8+n]
			for at := range data {
				if data[at] == 0x78 {
					if z, err := zlib.NewReader(bytes.NewReader(data[at:])); err == nil {
						text, _ := io.ReadAll(z)
						all = append(all, text...)
					}
				}
			}
			i += 12 + n
		}
	}
	return bytes.Contains(all, []byte(here)) || bytes.Contains(bytes.ReplaceAll(all, []byte("\n"), nil), []byte(hex.EncodeToString([]byte(here))))
}

func samePicture(t *testing.T, a, b []byte) {
	t.Helper()
	x, _, err := image.Decode(bytes.NewReader(a))
	if err != nil {
		t.Fatal(err)
	}
	y, _, err := image.Decode(bytes.NewReader(b))
	if err != nil {
		t.Fatal(err)
	}
	if fmt.Sprint(x) != fmt.Sprint(y) {
		t.Error("the picture changed")
	}
	if kind := Type(a); !bytes.Equal(notes(a, kind, colorNote), notes(b, kind, colorNote)) {
		t.Error("the colors changed")
	}
}

// Wherever a photo can say its place, that goes. All else it says stays.
func TestAPlaceGoes(t *testing.T) {
	photo := asJPEG(corners(60, 40))
	big, small := binary.AppendByteOrder(binary.BigEndian), binary.AppendByteOrder(binary.LittleEndian)
	attrs := `exif:GPSLatitude="12,34.5N ` + here + `" ps:City="` + here + `" drone:GpsLongitude='` + here + `' drone:Latitude="` + here + `"`
	elements := `<ps:Country>` + here + `</ps:Country><core:Location>` + here + `</core:Location><ext:LocationCreated><rdf:Bag><rdf:li ext:City="` + here + `"/></rdf:Bag></ext:LocationCreated>`
	news := iptc("\x5a"+here, "\x37"+taken, "\x5c"+here, "\x5f"+here, "\x65"+here, "\x50"+camera)
	thumb := withNotes(asJPEG(corners(8, 8)), app1(shot(big, where(gps))))
	split := irb(0x0404, news)
	long := slices.Concat(make([]byte, 0), []byte("http://ns.adobe.com/xmp/extension/\x00"), []byte(strings.Repeat("A", 32)))
	extended := func(x []byte) (out [][]byte) {
		for at, n := 0, len(x)/2+1; at < len(x); at += n {
			seg := binary.BigEndian.AppendUint32(bytes.Clone(long), uint32(len(x)))
			seg = binary.BigEndian.AppendUint32(seg, uint32(at))
			out = append(out, segment(0xe1, append(seg, x[at:min(at+n, len(x))]...)))
		}
		slices.Reverse(out)
		return out
	}
	both := xmpWith(attrs, elements)
	film := slices.Concat(box("ftyp", []byte("mp42")), box("moov", box("udta", box("\xa9xyz", []byte("\x00\x07\x15\xc7"+here)))))
	maker := field{id: 0x927c, kind: 7, data: []byte("Panorama\x00\x00" + here)}

	for name, b := range map[string][]byte{
		"exif":                    withNotes(photo, iccSegment(), app1(shot(big, where(gps)))),
		"exif, the other way":     withNotes(photo, app1(shot(small, where(gps)))),
		"exif under another mark": withNotes(photo, segment(0xe5, append([]byte("Exif\x00\x00"), shot(big, where(gps))...))),
		"two lots of exif":        withNotes(photo, app1(shot(big)), app1(shot(small, where(gps)))),
		"the maker's notes":       withNotes(photo, app1(shot(big, where(gps[:2]), field{id: 0x8769, kind: 4, table: []field{words(0x9003, taken), maker}}))),
		"inner tables with nothing behind": withNotes(photo, app1(asTIFF(big, []field{{id: 0x0112, kind: 3, data: []byte{0, 6}}, words(0x0110, camera),
			{id: 0x8769, kind: 4, table: []field{words(0x9003, taken), maker}, bare: true}, {id: 0x8825, kind: 4, table: gps, bare: true}}))),
		"one such right before the place": withNotes(photo, app1(asTIFF(big, []field{{id: 0x0112, kind: 3, data: []byte{0, 6}}, words(0x0110, camera), words(0x0132, taken),
			{id: 0x8769, kind: 4, table: []field{{id: 0x8827, kind: 3, data: []byte{0, 100}}}, bare: true}, {id: 0x8825, kind: 4, table: gps, bare: true}}))),
		"a thumbnail": withNotes(photo, app1(asTIFF(big, []field{{id: 0x0112, kind: 3, data: []byte{0, 6}}, words(0x0110, camera), words(0x0132, taken)},
			[]field{{id: 0x0201, kind: 4, data: thumb, led: true}, {id: 0x0202, kind: 4, data: binary.BigEndian.AppendUint32(nil, uint32(len(thumb)))}}))),
		"xmp in exif":          withNotes(photo, app1(shot(big, field{id: 0x02bc, kind: 1, data: both}))),
		"xmp":                  withNotes(photo, app1(shot(big)), xmpSegment(both)),
		"xmp in parts":         withNotes(photo, append(extended(both), app1(shot(big)))...),
		"iptc":                 withNotes(photo, app1(shot(big)), photoshop(slices.Concat(irb(0x03ed, make([]byte, 16)), irb(0x0404, news)))),
		"iptc in parts":        withNotes(photo, app1(shot(big)), photoshop(split[:40]), photoshop(split[40:])),
		"exif in photoshop's":  withNotes(photo, photoshop(irb(0x0422, shot(big, where(gps))))),
		"a photo behind it":    slices.Concat(withNotes(photo, app1(shot(big))), thumb),
		"a film behind it":     slices.Concat(withNotes(photo, app1(shot(big))), film),
		"words behind it":      slices.Concat(withNotes(photo, app1(shot(big, where(gps)))), []byte("tail "+here)),
		"a note nobody knows":  withNotes(photo, app1(shot(big, where(gps))), segment(0xe9, []byte("Trail\x00"+here))),
		"png exif":             pngWith(chunk("eXIf", shot(big, where(gps))), chunk("iCCP", append([]byte("P3\x00\x00"), squeeze(displayP3())...))),
		"png xmp":              pngWith(chunk("iTXt", append([]byte("XML:com.adobe.xmp\x00\x00\x00\x00\x00"), both...))),
		"png xmp, packed":      pngWith(chunk("iTXt", append([]byte("XML:com.adobe.xmp\x00\x01\x00\x00\x00"), squeeze(both)...))),
		"png exif as text":     pngWith(chunk("zTXt", append([]byte("Raw profile type exif\x00\x00"), squeeze(rawText("exif", append([]byte("Exif\x00\x00"), shot(big, where(gps))...)))...))),
		"png iptc as text":     pngWith(chunk("tEXt", append([]byte("Raw profile type iptc\x00"), rawText("iptc", irb(0x0404, news))...)), chunk("tEXt", []byte("Model\x00"+camera+taken))),
		"png words":            pngWith(chunk("tEXt", []byte("exif:GPSLatitude\x00"+here)), chunk("tEXt", []byte("Model\x00"+camera+taken))),
		"png, words behind it": append(pngWith(chunk("eXIf", shot(big, where(gps)))), here...),
		"webp exif":            webpWith(chunk4("EXIF", shot(small, where(gps)))),
		"webp xmp":             webpWith(chunk4("EXIF", shot(small)), chunk4("XMP ", both)),
		"heic":                 heicWith(shot(big, where(gps)), both),
	} {
		t.Run(name, func(t *testing.T) {
			if !traces(b) {
				t.Fatal("there is no place to take out")
			}
			out, _ := clean(t, b)
			if traces(out) {
				t.Errorf("the place is still there: %q", out[:min(len(out), 1500)])
			}
			if Type(b) != "image/png" && len(out) != len(b) {
				t.Errorf("%d bytes became %d", len(b), len(out))
			}
			plain := slices.Concat(out, unpacked(out))
			if !bytes.Contains(plain, []byte(camera)) && name != "png exif as text" || !bytes.Contains(plain, []byte(taken)) {
				t.Error("the camera or the time is gone")
			}
			if Type(b) != "" {
				samePicture(t, b, out)
				if was, is := orientation(notes(b, Type(b), exifNote)), orientation(notes(out, Type(b), exifNote)); was != is {
					t.Errorf("turned %d, was %d", is, was)
				}
			}
			if _, again := clean(t, out); again {
				t.Error("a second time changes it again")
			}
		})
	}
}

// unpacked is the text of a PNG in plain sight.
func unpacked(b []byte) (out []byte) {
	if Type(b) != "image/png" {
		return nil
	}
	for i := range b {
		if b[i] == 0x78 {
			if z, err := zlib.NewReader(bytes.NewReader(b[i:])); err == nil {
				text, _ := io.ReadAll(z)
				out = append(out, text...)
				if _, digits, ok := bytes.Cut(text, []byte("exif\n")); ok && len(digits) > 9 {
					x, _ := hex.DecodeString(string(bytes.ReplaceAll(digits[9:], []byte("\n"), nil)))
					out = append(out, x...)
				}
			}
		}
	}
	return out
}

// A picture that says no place is somebody's file, and arrives as it was.
func TestWithoutAPlaceNothingChanges(t *testing.T) {
	big := binary.AppendByteOrder(binary.BigEndian)
	photo := asJPEG(corners(60, 40))
	maker := field{id: 0x8769, kind: 4, table: []field{words(0x9003, taken), {id: 0x927c, kind: 7, data: []byte("Nobody knows this")}}}
	junk := shot(big)
	binary.BigEndian.PutUint32(junk[len(junk)-24:], 0x12345678) // where cameras leave an odd number behind a table
	thumb := asJPEG(corners(8, 8))
	two := asTIFF(big, []field{words(0x0110, camera)}, []field{{id: 0x0201, kind: 4, data: thumb, led: true}, {id: 0x0202, kind: 4, data: binary.BigEndian.AppendUint32(nil, uint32(len(thumb)))}})
	binary.BigEndian.PutUint32(two[bytes.Index(two, thumb)-4:], 0x12345678)
	codes := shot(big, field{id: 0xa005, kind: 4, data: []byte{0, 0, 0xff, 0xf0}})
	for name, b := range map[string][]byte{
		"a plain photo":                       photo,
		"an odd number behind the last table": withNotes(photo, app1(two)),
		"codes that point nowhere":            withNotes(photo, app1(codes)),
		"a search for satellites":             withNotes(photo, app1(shot(big, maker, where([]field{gps[0], words(9, "V"), words(18, "WGS-84")})))),
		"xmp with a mark in front":            withNotes(photo, xmpSegment(append([]byte("\ufeff"), xmpWith("", "")...))),
		"many notes": slices.Concat(withNotes(photo, iccSegment(), app1(shot(big, where(gps[:1]), maker)), xmpSegment(xmpWith(`ps:City=""`, `<ps:Country> </ps:Country>`)),
			photoshop(slices.Concat(irb(0x0404, iptc("\x50"+camera)), irb(0x0425, make([]byte, 16)))), segment(0xe7, []byte("anything"))), []byte("and more")),
		"an odd number":  withNotes(photo, app1(junk)),
		"a png":          pngWith(chunk("eXIf", shot(big)), chunk("iTXt", append([]byte("XML:com.adobe.xmp\x00\x00\x00\x00\x00"), xmpWith("", "")...)), chunk("abCd", []byte("?")), chunk("tEXt", []byte("Title\x00City lights"))),
		"a png cut off":  asPNG(corners(60, 40))[:120],
		"a webp":         webpWith(chunk4("EXIF", shot(big)), chunk4("XMP ", xmpWith("", "")), chunk4("ABCD", []byte("?"))),
		"a heic":         heicWith(shot(big), xmpWith("", "")),
		"a film":         slices.Concat(box("ftyp", []byte("qt  ")), box("moov", box("udta", box("\xa9nam", []byte(here))))),
		"words":          []byte("We met in " + here + " at noon."),
		"nothing at all": nil,
	} {
		if out, changed := clean(t, b); changed || !bytes.Equal(out, b) {
			t.Errorf("%s changed", name)
		}
	}
}

// What can't be read might be hiding a place, so it goes too. The photo keeps
// its colors, and which way up it is when that much can be read.
func TestNotesThatCannotBeReadGo(t *testing.T) {
	big := binary.AppendByteOrder(binary.BigEndian)
	photo := asJPEG(corners(60, 40))
	good := shot(big, where(gps))
	change := func(b []byte, do func(b []byte)) []byte { b = bytes.Clone(b); do(b); return b }
	entry := bytes.Index(good, []byte{0x88, 0x25, 0, 4})
	at := int(binary.BigEndian.Uint32(good[entry+8:]))
	lost := change(good, func(b []byte) { binary.BigEndian.PutUint32(b[entry+8:], 1<<30) })
	for name, x := range map[string]struct {
		b    []byte
		turn int
	}{
		"a pointer to nowhere":    {withNotes(photo, iccSegment(), app1(lost)), 6},
		"a pointer of no kind":    {withNotes(photo, app1(change(good, func(b []byte) { b[entry+3] = 99 }))), 6},
		"a position cut short":    {withNotes(photo, app1(good[:at+40])), 6},
		"a position of any size":  {withNotes(photo, app1(change(good, func(b []byte) { b[at] = 0xff }))), 6},
		"a position on top":       {withNotes(photo, app1(change(good, func(b []byte) { binary.BigEndian.PutUint32(b[at+2+24+8:], 10) }))), 6},
		"no beginning":            {withNotes(photo, app1(change(good, func(b []byte) { b[0] = 'X' }))), 1},
		"a note that goes on":     {change(withNotes(photo, app1(lost)), func(b []byte) { b[5] -= 9 }), 6},
		"xmp that stops":          {withNotes(photo, app1(shot(big)), xmpSegment(bytes.Replace(xmpWith("", "<ps:City>"+here), []byte("</rdf:RDF>"), nil, 1))), 6},
		"xmp in another alphabet": {withNotes(photo, xmpSegment([]byte("\xfe\xff\x00<"+here))), 1},
		"iptc that stops":         {withNotes(photo, photoshop(irb(0x0404, append(iptc("\x5a"+here), 0x1c, 2, 0x5a, 0x40, 0, 'E')))), 1},
		"blocks of no kind":       {withNotes(photo, photoshop([]byte("8BAD\x04\x04\x00\x00\x00\x00\x00\x20"+here))), 1},
		"png exif":                {pngWith(chunk("eXIf", lost)), 6},
		"png text packed badly":   {pngWith(chunk("zTXt", []byte("Raw profile type exif\x00\x00"+here))), 1},
		"png raw":                 {pngWith(chunk("tEXt", []byte("Raw profile type iptc\x00\niptc\n 9\n"+hex.EncodeToString([]byte(here))+"zz"))), 1},
		"png cut off in a note":   {asPNG(corners(60, 40))[:33], 1},
		"webp":                    {webpWith(chunk4("EXIF", lost)), 6},
	} {
		t.Run(name, func(t *testing.T) {
			b := x.b
			if name == "png cut off in a note" {
				b = append(b, "\x00\x00\x40\x00eXIfMM\x00*"+here...)
			}
			out, changed := clean(t, b)
			if !changed || traces(out) {
				t.Errorf("changed %v, and the place is there: %v", changed, traces(out))
			}
			kind := Type(b)
			if got := orientation(notes(out, kind, exifNote)); got != x.turn {
				t.Errorf("turned %d, want %d", got, x.turn)
			}
			if name != "png cut off in a note" {
				samePicture(t, b, out)
			}
		})
	}
}

// Nothing here may fail or harm a picture, whatever is wrong with its notes.
func TestAnyDamageLeavesThePicture(t *testing.T) {
	big := binary.AppendByteOrder(binary.BigEndian)
	both := xmpWith(`ps:City="`+here+`"`, "")
	random := rand.New(rand.NewSource(18))
	for _, whole := range [][]byte{
		withNotes(asJPEG(corners(60, 40)), app1(shot(big, where(gps))), xmpSegment(both), photoshop(irb(0x0404, iptc("\x5a"+here)))),
		pngWith(chunk("eXIf", shot(big, where(gps))), chunk("iTXt", append([]byte("XML:com.adobe.xmp\x00\x00\x00\x00\x00"), both...))),
		webpWith(chunk4("EXIF", shot(big, where(gps))), chunk4("XMP ", both)),
		heicWith(shot(big, where(gps)), both),
		slices.Concat(box("ftyp", []byte("qt  ")), box("moov", box("udta", box("\xa9xyz", []byte(here)), box("meta", make([]byte, 4), box("ilst", box("\xa9xyz", []byte(here))))))),
	} {
		for range 3000 {
			b := bytes.Clone(whole)
			for range 1 + random.Intn(4) {
				b[random.Intn(len(b))] = byte(random.Intn(256))
			}
			if random.Intn(3) == 0 {
				b = b[:random.Intn(len(b))]
			}
			if len(b) < 12 {
				continue
			}
			if Type(b) == "" && !isHEIC(b) {
				new(sweep).film(b)
				continue
			}
			before, _, err := image.Decode(bytes.NewReader(b))
			out, _, odd := withoutPlace(bytes.Clone(b))
			if odd != nil {
				continue // it isn't sent
			}
			after, _, now := image.Decode(bytes.NewReader(out))
			if err == nil && (now != nil || fmt.Sprint(before) != fmt.Sprint(after)) {
				t.Fatalf("the picture changed: %v\n%q", now, b)
			}
		}
	}
}

func TestAFilmLosesThePlaceAPhoneWrote(t *testing.T) {
	key := func(name string) []byte { return box("mdta", []byte(name)) }
	data := func(s string) []byte { return box("data", []byte("\x00\x00\x00\x01\x00\x00\x00\x00"+s)) }
	b := slices.Concat(
		box("ftyp", []byte("qt  ")),
		box("mdat", []byte("sound and picture")),
		box("moov",
			box("udta", box("\xa9xyz", []byte("\x00\x07\x15\xc7"+here)), box("loci", []byte(here)), box("\xa9mod", []byte(camera)), box("XMP_", xmpWith(`exif:GPSLatitude="`+here+`"`, ""))),
			box("meta",
				box("hdlr", make([]byte, 8), []byte("mdta"), make([]byte, 13)),
				box("keys", []byte{0, 0, 0, 0, 0, 0, 0, 2}, key("com.apple.quicktime.location.ISO6709"), key("com.apple.quicktime.creationdate")),
				box("ilst", box("\x00\x00\x00\x01", data(here)), box("\x00\x00\x00\x02", data(taken))))))
	out, changed := clean(t, b)
	if !changed || len(out) != len(b) || traces(out) {
		t.Errorf("changed %v: %q", changed, out)
	}
	for _, stays := range []string{"sound and picture", camera, taken} {
		if !bytes.Contains(out, []byte(stays)) {
			t.Errorf("%s is gone", stays)
		}
	}
}

// Nor do such files take much more memory than they are long.
func TestNoFileNeedsMuchMemory(t *testing.T) {
	photo, size := asJPEG(corners(8, 8)), 8<<20
	open := func(tag string) []byte { return bytes.Repeat([]byte(tag), size/len(tag)) }
	var news [][]byte
	for range size / 65_000 {
		news = append(news, photoshop(irb(0x0404, bytes.Repeat([]byte{0x1c, 2, 5, 0, 0}, 12_900))))
	}
	for name, b := range map[string][]byte{
		"elements in elements": webpWith(chunk4("XMP ", packet(string(open("<a>"))+string(open("</a>"))))),
		"many attributes":      webpWith(chunk4("XMP ", packet("<a "+string(open("b='' "))+"/>"))),
		"many places":          webpWith(chunk4("XMP ", packet(string(open("<GPS>1</GPS>"))))),
		"packed and nested":    pngWith(chunk("iTXt", append([]byte("XML:com.adobe.xmp\x00\x01\x00\x00\x00"), squeeze(packet(string(open("<a>")[:size/2])+string(open("</a>")[:size/2])))...))),
		"many lines of news":   withNotes(photo, news...),
	} {
		var before, after runtime.MemStats
		runtime.ReadMemStats(&before)
		_, _, err := withoutPlace(b)
		runtime.ReadMemStats(&after)
		if used := int(after.TotalAlloc-before.TotalAlloc) >> 20; err != nil || used > 100 {
			t.Errorf("%s: %d MB for %d MB, %v", name, used, len(b)>>20, err)
		}
	}
}

// Pictures that unpack to a lot are drawn one after the other.
func TestCostlyPicturesTakeTurns(t *testing.T) {
	large, small := Info{Type: "image/png", Width: 8064, Height: 6048}, Info{Type: "image/png", Width: 1200, Height: 900}
	done, also := takeRoom(nil, large), takeRoom(nil, small)
	next := make(chan func())
	go func() { next <- takeRoom(nil, large) }()
	select {
	case <-next:
		t.Fatal("two large ones at once")
	case <-time.After(50 * time.Millisecond):
	}
	also()
	done()
	(<-next)()
	if room.free != allRoom {
		t.Errorf("%d of %d left", room.free, allRoom)
	}
}

// Someone can pass on a picture from a stranger, and it may be made to keep this
// busy for hours or to use up the memory. It takes a moment or isn't sent.
func TestNoFileKeepsThisBusy(t *testing.T) {
	big := binary.AppendByteOrder(binary.BigEndian)
	number := func(n int) []byte { return binary.BigEndian.AppendUint32(nil, uint32(n)) }
	// Forty tables that all lead to the same small photo, which is made the same way.
	nested := asJPEG(corners(8, 8))
	for range 6 {
		tiff := number(0x4d4d002a)
		for i := range 41 {
			if tiff = append(tiff, number(8+i*30)...); i < 40 {
				tiff = slices.Concat(tiff, []byte("\x00\x02\x02\x01\x00\x04\x00\x00\x00\x01"), number(8+40*30), []byte("\x02\x02\x00\x04\x00\x00\x00\x01"), number(len(nested)))
			}
		}
		clear(tiff[len(tiff)-4:]) // no table follows the last one
		nested = withNotes(asJPEG(corners(8, 8)), app1(append(tiff, nested...)))
	}
	manyPlaces := make([]field, 300)
	for i := range manyPlaces {
		manyPlaces[i] = field{id: 0x8825, kind: 4, data: []byte{0, 0, 0x13, 0x88}}
	}
	manyPlaces[0] = words(0x0110, camera) // something that stays
	pointers := asTIFF(big, manyPlaces)
	pointers = append(pointers, make([]byte, 2<<20)...)
	copy(pointers[5000:], append([]byte{0xff, 0xff}, bytes.Repeat([]byte("\x00\x01\x00\x02\x00\x10\x00\x00\x00\x10\x00\x00"), 65535)...))
	lists := make([]field, 4000)
	for i := range lists {
		lists[i] = field{id: 0x014a, kind: 4, data: []byte{0, 0, 0, 8}}
	}
	longLists := append(asTIFF(big, lists), make([]byte, 8<<20)...)
	for i := range lists {
		binary.BigEndian.PutUint32(longLists[10+i*12+4:], 2<<20)
	}
	deep := make([]byte, 0, 16<<20)
	for n := cap(deep) - 1<<10; n > 1<<10; n -= 8 {
		deep = append(binary.BigEndian.AppendUint32(deep, uint32(n)), "udta"...)
	}
	deep = append(deep, make([]byte, 1<<10)...)
	whole := func(info, sizes string, item []byte, times int) []byte {
		return slices.Concat(box("ftyp", []byte("heic\x00\x00\x00\x00mif1")), box("meta", make([]byte, 4), box("iinf", []byte{0, 0, 0, 0, 0, 1}, box("infe", []byte("\x02\x00\x00\x00\x00\x01\x00\x00"+info+"\x00"))),
			box("iloc", []byte{0, 0, 0, 0}, []byte(sizes), binary.BigEndian.AppendUint16(nil, uint16(times)), bytes.Repeat(item, times))), make([]byte, 1<<20))
	}
	for name, b := range map[string][]byte{
		"photos within photos":      nested,
		"photos behind photos":      slices.Concat(asJPEG(corners(8, 8)), bytes.Repeat([]byte("\xff\xd8\xff\xd9"), 1<<20)),
		"news and then nothing":     withNotes(asJPEG(corners(8, 8)), append(slices.Repeat([][]byte{photoshop(bytes.Repeat([]byte("8BIM\x04\x04\x00\x00\x00\x00\x00\x00"), 5000))}, 30), slices.Repeat([][]byte{photoshop(make([]byte, 60_000))}, 60)...)...),
		"one place, many pointers":  webpWith(chunk4("EXIF", pointers)),
		"one list, many pointers":   webpWith(chunk4("EXIF", longLists)),
		"boxes in boxes":            slices.Concat(box("ftyp", []byte("qt  ")), deep),
		"the whole file, as a note": whole("Exif", "\x44\x00", []byte{0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0}, 300),
		"nothing, very often":       whole("hvc1", "\x00\x00", []byte{0, 1, 0, 0, 0xff, 0xff}, 65535),
		"packed over and over":      pngWith(slices.Repeat([][]byte{chunk("zTXt", append([]byte("Raw profile type exif\x00\x00"), squeeze(make([]byte, 8<<20))...))}, 200)...),
	} {
		t.Run(name, func(t *testing.T) {
			done := make(chan error, 1)
			go func() {
				if name == "boxes in boxes" {
					new(sweep).film(b)
				}
				_, _, err := withoutPlace(b)
				done <- err
			}()
			select {
			case err := <-done:
				if (err != nil) != (name == "the whole file, as a note") {
					t.Errorf("%v", err)
				}
			case <-time.After(5 * time.Second):
				t.Fatal("still at it")
			}
		})
	}
}
