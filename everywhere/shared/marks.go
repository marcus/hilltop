package shared

import (
	"bytes"
	"encoding/json"
	"errors"
	"image"
	"image/color"
	"image/draw"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/picture"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// Marking up a picture. The screens know what a mark looks like, and draw it.
// Here the picture as it came is set aside, the marks are written down beside
// it, and the file that goes is made. In waiting/<id>/ there is then
//
//	corner.png            what goes, with the marks in it
//	original/corner.png   the picture as it came
//	marks.json            the marks, as Markup.swift writes them
//
// What someone hid or cut away is taken out of the pixels here, whatever the
// screens drew, and only finished pixels are written.

const (
	marksName = "marks.json"
	setAside  = "original"
	toDrawOn  = "-whole"
)

// Marks is what is known about a marked picture without reading its marks. The
// same as WaitingFile.Marks in Swift.
type Marks struct {
	// The name of the picture as it came, and its shape.
	Original string `json:"original"`
	Width    int    `json:"width"`
	Height   int    `json:"height"`
	// Numbers placed on it, in order, and the first one's number.
	Numbers []string `json:"numbers"`
	First   int      `json:"first"`
	// Goes up with every change.
	Version int `json:"version"`
	// The file shows the marks as they are now. Until it does, it can't be sent.
	Drawn bool `json:"drawn"`
}

// drawing is the part of marks.json that matters here.
type drawing struct {
	Marks []struct {
		ID     string       `json:"id"`
		Kind   string       `json:"kind"`
		Points [][2]float64 `json:"points"`
	} `json:"marks"`
	Crop *[2][2]float64 `json:"crop"` // where it starts, and its size
}

var kinds = []string{"pen", "line", "arrow", "box", "oval", "text", "number", "hide"}

// readMarkup refuses what it doesn't know. A later version may hide something in
// a way this one can't.
func readMarkup(b []byte) (m drawing, err error) {
	if err = json.Unmarshal(b, &m); err != nil {
		return m, err
	}
	for _, k := range m.Marks {
		if !slices.Contains(kinds, k.Kind) || len(k.Points) == 0 || k.Kind == "hide" && len(k.Points) != 2 {
			return m, errors.New("a mark this can't draw")
		}
	}
	return m, nil
}

func (m drawing) numbers() []string {
	out := []string{}
	for _, k := range m.Marks {
		if k.Kind == "number" {
			out = append(out, k.ID)
		}
	}
	return out
}

// whole gives the pixels that two points take in, up to the last one they touch.
func whole(a, b [2]float64) image.Rectangle {
	near := func(v float64) int { return int(math.Floor(max(min(v, 1<<30), -1<<30))) }
	far := func(v float64) int { return int(math.Ceil(max(min(v, 1<<30), -1<<30))) }
	return image.Rect(near(min(a[0], b[0])), near(min(a[1], b[1])), far(max(a[0], b[0])), far(max(a[1], b[1])))
}

// Piece is part of what the screens drew: marks on nothing, at the picture's own
// size, and where it goes.
type Piece struct {
	X   int    `json:"x"`
	Y   int    `json:"y"`
	PNG []byte `json:"png"`
}

var cover = image.NewUniform(color.RGBA{0x10, 0x14, 0x18, 0xff})

// flatten makes one picture of a picture and its marks.
func flatten(original []byte, m drawing, pieces []Piece) (image.Image, picture.Info, error) {
	img, info, err := picture.Whole(original)
	if err != nil {
		return nil, info, err
	}
	// First of all, so that nothing after this can bring it back.
	for _, k := range m.Marks {
		if k.Kind == "hide" {
			draw.Draw(img, whole(k.Points[0], k.Points[1]), cover, image.Point{}, draw.Src)
		}
	}
	for _, p := range pieces {
		size, err := png.DecodeConfig(bytes.NewReader(p.PNG))
		if err != nil || !picture.Fits(size.Width, size.Height) {
			return nil, info, errors.New("not a drawing")
		}
		ink, err := png.Decode(bytes.NewReader(p.PNG))
		if err != nil {
			return nil, info, err
		}
		draw.Draw(img, ink.Bounds().Add(image.Pt(p.X, p.Y)), ink, ink.Bounds().Min, draw.Over)
	}
	if m.Crop == nil {
		return img, info, nil
	}
	at, size := m.Crop[0], m.Crop[1]
	keep := whole(at, [2]float64{at[0] + size[0], at[1] + size[1]}).Intersect(img.Rect)
	if keep.Empty() {
		return nil, info, errors.New("nothing is left")
	}
	return img.SubImage(keep), info, nil
}

// ending gives a name the ending that fits what is in the file.
func ending(name string, isJPEG bool) string {
	ext := filepath.Ext(name)
	is := strings.ToLower(ext)
	switch {
	case isJPEG && (is == ".jpg" || is == ".jpeg"), !isJPEG && is == ".png":
		return name
	case isJPEG:
		return strings.TrimSuffix(name, ext) + ".jpg"
	}
	return strings.TrimSuffix(name, ext) + ".png"
}

func (f *WaitingFile) folder() string { return filepath.Join(room(), f.ID) }

// source is the picture as it came.
func (f *WaitingFile) source() string {
	if f.Marks != nil {
		return filepath.Join(f.folder(), setAside, filepath.Base(f.Marks.Original))
	}
	return filepath.Join(f.folder(), filepath.Base(f.Name))
}

// findMarks makes what the message box says of a picture agree with its folder,
// when Hilltop stopped before it was written down. From its first mark on, a
// picture is never taken for a plain one.
func (f *WaitingFile) findMarks() {
	b, err := os.ReadFile(filepath.Join(f.folder(), marksName))
	kept, _ := os.ReadDir(filepath.Join(f.folder(), setAside))
	if err != nil && len(kept) == 0 {
		f.Marks = nil // taken off
	}
	if err != nil || len(kept) != 1 {
		return
	}
	if f.Marks == nil {
		f.Marks = &Marks{Original: kept[0].Name(), Numbers: []string{}, First: 1}
		if src, err := os.Open(f.source()); err == nil {
			defer src.Close()
			if info, err := picture.LookReader(src); err == nil {
				f.Marks.Width, f.Marks.Height = info.Width, info.Height
			}
		}
		if m, err := readMarkup(b); err == nil {
			f.Marks.Numbers = m.numbers()
		}
	}
	// Something may have been hidden after the box last heard of it, so the file
	// is always made again before it goes.
	f.Marks.Drawn = false
	// Drawn into, it can have another ending.
	for _, isJPEG := range []bool{true, false} {
		if _, err := os.Stat(filepath.Join(f.folder(), filepath.Base(f.Name))); err != nil {
			f.Name = ending(kept[0].Name(), isJPEG)
		}
	}
}

// Canvas is a picture to draw on, with the marks that are on it already.
type Canvas struct {
	Seen
	Marks string `json:"marks,omitempty"`
}

// MarkUp opens a waiting picture as it came. Its size is the picture's own, also
// when the copy to look at is smaller.
func (h *Client) MarkUp(f WaitingFile) Canvas {
	failed := func(why string) Canvas { return Canvas{Seen: Seen{Outcome: Outcome{&Problem{"no_picture", why}}}} }
	if !plainID.MatchString(f.ID) {
		return failed("This picture can’t be shown.")
	}
	var marks []byte
	if f.Marks != nil {
		// Never opened as if there were none. The next mark would be saved over
		// them, and one of them may hide something.
		var err error
		if marks, err = os.ReadFile(filepath.Join(f.folder(), marksName)); err == nil {
			_, err = readMarkup(marks)
		}
		if err != nil {
			return failed("Hilltop can’t read the marks on this picture. They haven’t been changed.")
		}
	}
	b, err := os.ReadFile(f.source())
	if err != nil {
		return failed("This picture can’t be shown.")
	}
	info, err := picture.Look(b)
	if err != nil {
		return failed("This picture can’t be shown.")
	}
	c, err := picture.Render(b, true)
	if err != nil {
		return failed("This picture can’t be shown.")
	}
	h.album.mu.Lock()
	h.album.keep(f.ID+toDrawOn, c.Data)
	h.album.mu.Unlock()
	return Canvas{Seen{URL: albumPath + f.ID + toDrawOn, Width: info.Width, Height: info.Height}, string(marks)}
}

// MarksOf gives the marks as they were last written down.
func (h *Client) MarksOf(f WaitingFile) Canvas {
	b, err := []byte(nil), error(errors.New("not a file here"))
	if plainID.MatchString(f.ID) {
		b, err = os.ReadFile(filepath.Join(f.folder(), marksName))
	}
	if err != nil {
		return Canvas{Seen: Seen{Outcome: Outcome{&Problem{"not_drawn", "Hilltop can’t read the marks on " + client.FileName(f.Name, "") + ", so it wasn’t sent. Remove the marks, or take the picture out."}}}}
	}
	return Canvas{Marks: string(b)}
}

// CloseMarkUp lets go of the copy that was drawn on.
func (h *Client) CloseMarkUp(id string) {
	h.album.mu.Lock()
	defer h.album.mu.Unlock()
	delete(h.album.drawn, id+toDrawOn)
}

// Cut is the part of a waiting picture that goes into someone's icon.
type Cut struct {
	Path string `json:"path,omitempty"`
	Outcome
}

// CutPicture writes the square that starts at x and y down as a file. All three
// are parts of the picture's width. The command makes the small copy others get.
func (h *Client) CutPicture(id string, x, y, side float64) Cut {
	failed := Cut{Outcome: Outcome{&Problem{"no_picture", "Hilltop can’t use this picture. Try another one."}}}
	h.album.mu.Lock()
	drawn := h.album.drawn[id+toDrawOn]
	h.album.mu.Unlock()
	im, _, err := image.Decode(bytes.NewReader(drawn)) // our own copy
	if err != nil || !plainID.MatchString(id) {
		return failed
	}
	all := im.Bounds()
	at := func(part float64) int { return int(math.Round(part * float64(all.Dx()))) }
	from := image.Rect(0, 0, at(side), at(side)).Add(image.Pt(at(x), at(y))).Add(all.Min).Intersect(all)
	if from.Empty() {
		return failed
	}
	square := image.NewRGBA(image.Rect(0, 0, from.Dx(), from.Dy()))
	draw.Draw(square, square.Rect, im, from.Min, draw.Src)
	path := filepath.Join(room(), id, "icon.png")
	f, err := os.OpenFile(path, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0600)
	if err == nil {
		err = (&png.Encoder{CompressionLevel: png.BestSpeed}).Encode(f, square)
		if e := f.Close(); err == nil {
			err = e
		}
	}
	if err != nil {
		return Cut{Outcome: Outcome{noRoom}}
	}
	return Cut{Path: path}
}

// TakeSent copies a picture somebody sent, to draw on.
func (h *Client) TakeSent(id, chat, message, file string) WaitingFile {
	turn := h.turn.Load()
	path, p := h.original(chat, message, file)
	if p == nil && turn != h.turn.Load() {
		p = unfinished()
	}
	if p != nil {
		return WaitingFile{ID: id, Outcome: Outcome{p}}
	}
	return h.TakeIn(id, path)
}

// KeepMarks writes the marks down, and before the first of them sets the
// picture aside as it came.
func (h *Client) KeepMarks(f WaitingFile, marks string) Outcome {
	h.marking.Lock()
	defer h.marking.Unlock()
	if !plainID.MatchString(f.ID) {
		return Outcome{unfinished()}
	}
	if _, err := readMarkup([]byte(marks)); err != nil {
		return Outcome{unfinished()}
	}
	kept := filepath.Join(f.folder(), setAside)
	if f.Marks == nil {
		f.Marks = &Marks{Original: f.Name}
		if _, err := os.Stat(f.source()); err != nil {
			// Under another name until all of it is there.
			half := filepath.Join(f.folder(), "half")
			os.Remove(half)
			if os.Mkdir(kept, 0700) != nil && !isFolder(kept) {
				return Outcome{noRoom}
			}
			_, err := copyTo(half, filepath.Join(f.folder(), filepath.Base(f.Name)), nil)
			if err == nil {
				err = os.Rename(half, f.source())
			}
			if err != nil {
				os.Remove(half)
				return Outcome{noRoom}
			}
		}
	}
	if err := replace(filepath.Join(f.folder(), marksName), []byte(marks)); err != nil {
		return Outcome{noRoom}
	}
	return Outcome{}
}

func isFolder(path string) bool {
	about, err := os.Stat(path)
	return err == nil && about.IsDir()
}

// replace writes a file whole, or leaves the one that is there.
func replace(path string, b []byte) error {
	half := path + ".half"
	defer os.Remove(half)
	if err := os.WriteFile(half, b, 0600); err != nil {
		return err
	}
	return os.Rename(half, path)
}

// DrawMarks makes the file that goes, from the marks as they were last written down.
func (h *Client) DrawMarks(f WaitingFile, pieces []Piece) WaitingFile {
	h.marking.Lock()
	defer h.marking.Unlock()
	failed := func(why string) WaitingFile {
		return WaitingFile{ID: f.ID, Outcome: Outcome{&Problem{"not_drawn", why}}}
	}
	name := client.FileName(f.Name, "")
	unfinished := "Hilltop couldn’t finish the marks on " + name + ". Check that your disk isn’t full and try again."
	if !plainID.MatchString(f.ID) || f.Marks == nil {
		return failed(unfinished)
	}
	b, err := os.ReadFile(filepath.Join(f.folder(), marksName))
	var m drawing
	if err == nil {
		m, err = readMarkup(b)
	}
	if err != nil {
		return failed("Hilltop can’t read the marks on " + name + ", so it wasn’t sent. Remove the marks, or take the picture out.")
	}
	original, err := os.ReadFile(f.source())
	if err != nil {
		return failed(unfinished)
	}
	img, info, err := flatten(original, m, pieces)
	if err != nil {
		return failed(unfinished)
	}
	isJPEG, taken := info.Type == "image/jpeg", picture.Taken(original)
	out, err := picture.Encode(img, isJPEG, taken)
	if err == nil && !isJPEG && len(out) > proto.FileBytes { // so that the server keeps it
		isJPEG = true
		out, err = picture.Encode(img, isJPEG, taken)
	}
	before := filepath.Join(f.folder(), filepath.Base(f.Name))
	f.Name = ending(filepath.Base(f.Marks.Original), isJPEG)
	f.Path = filepath.Join(f.folder(), f.Name)
	if err != nil || replace(f.Path, out) != nil {
		f.Name = name
		return failed(unfinished)
	}
	if before != f.Path {
		os.Remove(before)
	}
	f.Size, f.Width, f.Height = int64(len(out)), img.Bounds().Dx(), img.Bounds().Dy()
	h.redraw(&f)
	return f
}

// redraw is for a file that has changed under the same name.
func (h *Client) redraw(f *WaitingFile) {
	h.album.mu.Lock()
	delete(h.album.drawn, f.ID)
	h.album.mu.Unlock()
	h.show(f)
}

// RemoveMarks gives the picture back as it came.
func (h *Client) RemoveMarks(f WaitingFile) WaitingFile {
	h.marking.Lock()
	defer h.marking.Unlock()
	if !plainID.MatchString(f.ID) || f.Marks == nil {
		return WaitingFile{ID: f.ID, Outcome: Outcome{unfinished()}}
	}
	before := filepath.Join(f.folder(), filepath.Base(f.Name))
	name := filepath.Base(f.Marks.Original)
	to := filepath.Join(f.folder(), name)
	b, err := os.ReadFile(f.source())
	if err == nil {
		err = replace(to, b)
	}
	if err != nil {
		why := "Hilltop couldn’t take the marks off " + client.FileName(f.Name, "") + ". Check that your disk isn’t full and try again."
		return WaitingFile{ID: f.ID, Outcome: Outcome{&Problem{"not_drawn", why}}}
	}
	// The marks go first. While they are there, the picture counts as marked.
	os.Remove(filepath.Join(f.folder(), marksName))
	os.RemoveAll(filepath.Join(f.folder(), setAside))
	if before != to {
		os.Remove(before)
	}
	f.Name, f.Path, f.Size, f.Width, f.Height, f.Marks, f.Unkept = name, to, int64(len(b)), f.Marks.Width, f.Marks.Height, nil, nil
	h.redraw(&f)
	return f
}

// CopyMarked puts the picture on the clipboard as it looks now.
func (h *Client) CopyMarked(f WaitingFile, marks string, pieces []Piece) Outcome {
	return CopyMarkedTo(h, f, marks, pieces, h.CopyPath)
}

func CopyMarkedTo(h *Client, f WaitingFile, marks string, pieces []Piece, copyPath func(string, []byte) bool) Outcome {
	turn := h.turn.Load()
	m, err := readMarkup([]byte(marks))
	if !plainID.MatchString(f.ID) || err != nil {
		return Outcome{unfinished()}
	}
	b, err := os.ReadFile(f.source())
	if err != nil {
		return Outcome{unfinished()}
	}
	img, _, err := flatten(b, m, pieces)
	if err != nil {
		return Outcome{unfinished()}
	}
	out, err := picture.Encode(img, false, "")
	if err != nil {
		return Outcome{unfinished()}
	}
	path, err := h.handOver(ending(filepath.Base(f.source()), false), turn, func(to string) error { return os.WriteFile(to, out, 0600) })
	if err != nil || !copyPath(path, out) {
		return Outcome{unfinished()}
	}
	return Outcome{}
}
