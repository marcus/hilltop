package client

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/picture"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// A file goes with a message. Whoever sends or opens one keeps a copy in the
// profile, which outlives the server's. A name never decides where anything is
// written. <file> stands for everything its message says about it:
//
//	<profile>/files/<chat>/<file>/kept/<name>    the file, read-only
//	<profile>/files/<chat>/<file>/small.png      a fresh copy for the chat
//	<profile>/files/<chat>/<file>/large.jpg      and one to look at closely

// Attachment is how a message carries a file. Only members can read it.
type Attachment struct {
	ID     string          `json:"id"`
	Key    []byte          `json:"key"`
	Name   string          `json:"name"`
	Type   string          `json:"type,omitempty"`
	Size   int64           `json:"size"`
	SHA256 []byte          `json:"sha256"`
	Width  int             `json:"width,omitempty"` // of a picture, the right way up
	Height int             `json:"height,omitempty"`
	Frame  json.RawMessage `json:"frame,omitempty"` // optional so an unknown format still shows the picture

	ref string // what front ends and folders call it
}

// refer names a file after its ID, its contents and its name together. Any
// member may put another file behind an ID that has run out, so the ID alone
// could find a copy of something else.
func (a Attachment) refer() Attachment {
	h := sha256.Sum256(fmt.Appendf(nil, "hilltop/file\n%s\n%x\n%s", a.ID, a.SHA256, a.Name))
	a.ref = hex.EncodeToString(h[:16])
	return a
}

// files reads what a message carries. Everything in it is the sender's word,
// so it is checked and cleaned here, once, for every use. more reports
// something this version cannot read.
func (b Body) files() (out []Attachment, more bool) {
	seen := map[string]bool{}
	for _, raw := range b.Attachments {
		var a Attachment
		if json.Unmarshal(raw, &a) != nil || !proto.ValidID(a.ID, 16) || len(a.Key) != 32 || len(a.SHA256) != 32 || a.Size < 0 || a.Size > proto.StraightBytes || seen[a.ID] || len(out) == proto.MessageFiles {
			more = true
			continue
		}
		seen[a.ID] = true
		a = a.refer() // by the name as it was sent
		if !kindOfFile.MatchString(a.Type) {
			a.Type = ""
		}
		if a.straight() || pictureTypes[a.Type] == nil || !picture.Fits(a.Width, a.Height) {
			a.Width, a.Height = 0, 0
		}
		a.Name = FileName(a.Name, a.Type)
		out = append(out, a)
	}
	return
}

func (a Attachment) isPicture() bool { return a.Width > 0 }

// straight is true for a file too large for the server to keep. See straight.go.
func (a Attachment) straight() bool { return a.Size > proto.FileBytes }

// Frame travels with a marked still. Message and File are the public IDs
// of the original clip in this thread. X and Y are fractions from the top
// left of the displayed picture, after rotation and without letterboxing.
type Frame struct {
	Message string  `json:"message"`
	File    string  `json:"file"`
	MS      int64   `json:"ms"`
	X       float64 `json:"x"`
	Y       float64 `json:"y"`
}

func (f Frame) valid() bool {
	return proto.ValidID(f.Message, 16) && proto.ValidID(f.File, 16) &&
		f.MS >= 0 && f.X >= 0 && f.X <= 1 && f.Y >= 0 && f.Y <= 1
}

// File type hints vary by platform. The player decides what it can play.
func (a Attachment) video() bool {
	if a.isPicture() {
		return false
	}
	switch strings.ToLower(filepath.Ext(a.Name)) {
	case ".mov", ".mp4", ".m4v", ".webm":
		return true
	}
	return strings.HasPrefix(a.Type, "video/")
}

// A clip can disappear while the reply is still a draft. Deletion keeps
// the thread but erases the file list, so check the file only on live messages.
func (f Frame) inThread(tx *sql.Tx, chat, thread string) bool {
	if !f.valid() || thread == "" {
		return false
	}
	var kind, raw string
	if tx.QueryRow(`SELECT kind, body FROM entries WHERE chat=? AND id=? AND thread=?`, chat, f.Message, thread).Scan(&kind, &raw) != nil {
		return false
	}
	if kind == "deleted" {
		return true
	}
	var b Body
	if kind != "message" || json.Unmarshal([]byte(raw), &b) != nil {
		return false
	}
	files, _ := b.files()
	for _, file := range files {
		if file.ref == f.File && file.video() {
			return true
		}
	}
	return false
}

// File is a file as every front end sees it.
type File struct {
	ID   string `json:"id"`
	Name string `json:"name"` // safe to show and to write
	Type string `json:"type,omitempty"`
	Size int64  `json:"size"`
	// Picture means an app can show it. Width and Height are its shape, known
	// before it arrives.
	Picture bool   `json:"picture,omitempty"`
	Video   bool   `json:"video,omitempty"`
	Frame   *Frame `json:"frame,omitempty"`
	Width   int    `json:"width,omitempty"`
	Height  int    `json:"height,omitempty"`
	// Path is the copy on this computer, once there is one.
	Path string `json:"path,omitempty"`
	// Expires is when the server lets go of it. Gone means it has, and there
	// is no copy here.
	Expires int64 `json:"expires,omitempty"`
	Gone    bool  `json:"gone,omitempty"`
	// Straight means the server doesn't keep it. It comes from a computer that
	// has it, while Hilltop runs there.
	Straight bool `json:"straight,omitempty"`
	// Placed means the message's question shows it where it belongs.
	Placed bool `json:"placed,omitempty"`
}

// summary says what a message carries, for a list, a notification or a quote.
func summary(files []File) string {
	pictures := 0
	for _, f := range files {
		if f.Picture {
			pictures++
		}
	}
	switch {
	case len(files) == 0:
		return ""
	case len(files) == 1 && pictures == 1:
		return "Picture"
	case len(files) == 1:
		return files[0].Name
	case pictures == len(files):
		return fmt.Sprintf("%d pictures", pictures)
	}
	return fmt.Sprintf("%d files", len(files))
}

func (c *Client) fileFolder(chat string) string {
	return filepath.Join(c.Store.Dir(), "files", chat)
}

// place is where a file's copies are kept. It is empty unless the chat's ID is
// a plain one, since that comes from a server.
func (c *Client) place(chat string, a Attachment) string {
	if !proto.ValidID(chat, 16) || !proto.ValidID(a.ref, 16) {
		return ""
	}
	return filepath.Join(c.fileFolder(chat), a.ref)
}

// kept finds the copy on this computer.
func (c *Client) kept(chat string, a Attachment) string {
	dir := c.place(chat, a)
	if dir == "" {
		return ""
	}
	found, _ := os.ReadDir(filepath.Join(dir, "kept"))
	for _, f := range found {
		if f.Type().IsRegular() {
			return filepath.Join(dir, "kept", f.Name())
		}
	}
	return ""
}

func (c *Client) fileView(chat string, a Attachment, at int64, sent bool) File {
	f := File{ID: a.ref, Name: a.Name, Type: a.Type, Size: a.Size, Picture: a.isPicture(), Video: a.video(), Width: a.Width, Height: a.Height, Path: c.kept(chat, a), Straight: a.straight()}
	if f.Picture && len(a.Frame) > 0 {
		var frame Frame
		if json.Unmarshal(a.Frame, &frame) == nil && frame.valid() {
			f.Frame = &frame
		}
	}
	if sent {
		f.Expires = at + (proto.FileDays * 24 * time.Hour).Milliseconds()
		f.Gone = f.Path == "" && f.Expires <= c.now()
	}
	return f
}

// staging makes a folder to build a file's copies in. The finished folder is
// moved into place whole, so a half-written copy is never found.
func (c *Client) staging(chat string) (string, error) {
	dir := c.fileFolder(chat)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return "", err
	}
	// Whatever an interrupted process left behind.
	for _, left := range []struct {
		name string
		days time.Duration
	}{{".new-*", 1}, {".part-*", proto.FileDays}} {
		old, _ := filepath.Glob(filepath.Join(dir, left.name))
		for _, o := range old {
			if st, err := os.Stat(o); err == nil && time.Since(st.ModTime()) > left.days*24*time.Hour {
				os.RemoveAll(o)
			}
		}
	}
	tmp, err := os.MkdirTemp(dir, ".new-")
	if err != nil {
		return "", err
	}
	return tmp, os.Mkdir(filepath.Join(tmp, "kept"), 0700)
}

// settleFile finishes a staged copy and puts it in place.
func (c *Client) settleFile(tmp, chat string, a Attachment) (string, error) {
	path := filepath.Join(tmp, "kept", a.Name)
	if err := markDownloaded(path); err != nil {
		return "", err
	}
	// Read-only, so that nothing changes it before it is sent, and what is
	// kept stays what was sent.
	if err := os.Chmod(path, 0400); err != nil {
		return "", err
	}
	if err := os.Rename(tmp, c.place(chat, a)); err != nil {
		if have := c.kept(chat, a); have != "" {
			return have, nil // another process was first
		}
		return "", err
	}
	return c.kept(chat, a), nil
}

// keep copies files into the profile, ready to send. What is sent is the file
// as it was at that moment, whatever happens to the original.
func (c *Client) keep(chat string, paths []string) (out []Attachment, err error) {
	defer func() {
		if err != nil {
			c.dropFiles(chat, out)
			out = nil
		}
	}()
	if len(paths) > proto.MessageFiles {
		return out, fail("too_many_files", fmt.Sprintf("Send up to %d files at a time.", proto.MessageFiles))
	}
	for _, path := range paths {
		a, err := c.keepOne(chat, path)
		if err != nil {
			return out, err
		}
		out = append(out, a)
	}
	return out, nil
}

func (c *Client) keepOne(chat, path string) (a Attachment, err error) {
	name := FileName(filepath.Base(path), "")
	noFile := fail("no_file", "Hilltop can’t read "+name+".")
	// Looked at before it is opened, because opening a pipe would wait.
	if st, err := os.Stat(path); err != nil {
		return a, noFile
	} else if st.IsDir() {
		return a, fail("folder", name+" is a folder. Compress it, then send that.")
	} else if !st.Mode().IsRegular() {
		return a, noFile
	} else if st.Size() > proto.StraightBytes {
		return a, fail("too_large", name+" is too large. Hilltop sends files up to 1 TB.")
	}
	src, err := os.Open(path)
	if err != nil {
		return a, noFile
	}
	defer src.Close()
	tmp, err := c.staging(chat)
	if err != nil {
		return a, errNoRoomHere
	}
	defer os.RemoveAll(tmp)
	a = Attachment{ID: cryptokit.ID(), Key: cryptokit.Random(32)}
	// The name may gain an ending once it is known to be a picture.
	draft := filepath.Join(tmp, "draft")
	if copyFile(draft, path) != nil {
		return a, errNoRoomHere
	}
	h := sha256.New()
	if a.Size, err = hashInto(h, draft); err != nil {
		return a, errNoRoomHere
	}
	a.SHA256 = h.Sum(nil)
	if a.Type, a.Width, a.Height = describe(draft, name); a.straight() {
		a.Width, a.Height = 0, 0
	}
	a.Name = FileName(name, a.Type)
	a = a.refer()
	if err := os.Rename(draft, filepath.Join(tmp, "kept", a.Name)); err != nil {
		return a, errNoRoomHere
	}
	if _, err := c.settleFile(tmp, chat, a); err != nil {
		return a, errNoRoomHere
	}
	return a, nil
}

var errNoRoomHere = fail("no_room_here", "Hilltop couldn’t make a copy of the file. Check that there’s room for it and try again.")

// describe says what a file is. A picture is recognized by what is in it.
// Anything else goes by its ending, which only tells a reader what to expect.
func describe(path, name string) (kind string, w, h int) {
	f, err := os.Open(path)
	if err != nil {
		return "", 0, 0
	}
	defer f.Close()
	if info, err := picture.LookReader(f); err == nil {
		return info.Type, info.Width, info.Height
	}
	kind, _, _ = strings.Cut(mime.TypeByExtension(strings.ToLower(filepath.Ext(name))), ";")
	if pictureTypes[kind] != nil || !kindOfFile.MatchString(kind) {
		kind = "" // it says it is a picture and is not one
	}
	return kind, 0, 0
}

func (c *Client) dropFiles(chat string, files []Attachment) {
	for _, a := range files {
		if dir := c.place(chat, a); dir != "" {
			os.RemoveAll(dir)
			os.Remove(filepath.Join(c.fileFolder(chat), ".part-"+a.ref)) // one that was still coming
		}
	}
}

// Messages with files, from when they are written until they are posted. They
// go from here and never join the outbox, so a large file doesn't hold up the
// words after it, and a Hilltop from before files, running on this profile
// until it restarts, cannot post one without its files.
const uploadSchema = `
CREATE TABLE IF NOT EXISTS uploads(chat TEXT NOT NULL, entry TEXT NOT NULL, state TEXT NOT NULL DEFAULT 'waiting', tries INTEGER NOT NULL DEFAULT 0,
  lease INTEGER NOT NULL DEFAULT 0, owner TEXT NOT NULL DEFAULT '', preview INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(chat, entry));
`

// The states of an upload. Failed ones wait for someone to try again.
const (
	upWaiting = "waiting"
	upSent    = "sent" // on the server, its message not yet posted
	upFailed  = "failed"
)

// uploadLease is how long one process has an upload to itself without saying
// it is still at work. It outlasts sending one piece.
const uploadLease = 3 * time.Minute

// awaitUpload lines a message up for its files, and with preview for the preview
// of its link before them.
func (c *Client) awaitUpload(tx *sql.Tx, chat, entry string, preview bool) error {
	owner, until := "", int64(0)
	if !c.Local {
		// This process sends it. A listener beside it should not start too.
		owner, until = c.self, c.now()+uploadLease.Milliseconds()
	}
	_, err := tx.Exec(`INSERT INTO uploads(chat, entry, owner, lease, preview) VALUES(?,?,?,?,?)`, chat, entry, owner, until, preview)
	touch(tx, chat)
	return err
}

// Progress says how much of a file has gone or come.
type Progress struct {
	Message string `json:"message"`
	File    string `json:"file"`
	Done    int64  `json:"done"`
	Total   int64  `json:"total"`
}

// steady passes progress on at most ten times a second, and always the end.
func steady(tell func(Progress)) func(Progress) {
	if tell == nil {
		return func(Progress) {}
	}
	var last time.Time
	return func(p Progress) {
		if now := time.Now(); p.Done >= p.Total || now.Sub(last) >= 100*time.Millisecond {
			last = now
			tell(p)
		}
	}
}

// claim takes an upload for this process, or finds it taken.
func (c *Client) claim(chat, entry string) (ok bool) {
	c.Store.Update(func(tx *sql.Tx) error {
		now := c.now()
		res, err := tx.Exec(`UPDATE uploads SET lease=?, owner=? WHERE chat=? AND entry=? AND state='waiting' AND (lease<=? OR owner=?)`,
			now+uploadLease.Milliseconds(), c.self, chat, entry, now, c.self)
		if err == nil {
			n, _ := res.RowsAffected()
			ok = n == 1
		}
		return err
	})
	return
}

func (c *Client) letGo(chat, entry string) {
	c.Store.Update(func(tx *sql.Tx) error {
		_, err := tx.Exec(`UPDATE uploads SET lease=0, owner='' WHERE chat=? AND entry=? AND owner=?`, chat, entry, c.self)
		return err
	})
}

// upload sends the files of one message. The next sync posts it. It returns
// errOffline when it should be tried again later, carrying on from the
// last piece that arrived.
func (c *Client) upload(ctx context.Context, chat, entry string, tell func(Progress)) error {
	if !c.claim(chat, entry) {
		return nil // another process has it, or there is nothing to send
	}
	defer c.letGo(chat, entry)
	ch, err := c.Store.Chat(chat)
	if err != nil || ch.State != Active && ch.State != Leaving {
		return err
	}
	var text string
	if c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT COALESCE(json_extract(body, '$.text'), '') FROM entries WHERE chat=?1 AND id=?2 AND EXISTS (SELECT 1 FROM uploads WHERE chat=?1 AND entry=?2 AND preview=1)`, chat, entry).Scan(&text)
	}) == nil {
		if err := c.giveCard(ctx, chat, entry, text); err != nil {
			return err
		}
	}
	files := c.carried(chat, entry)
	problem := ""
	for _, a := range files {
		if problem, err = c.uploadOne(ctx, ch, entry, a, steady(tell)); err != nil {
			return err
		}
		if problem != "" {
			break
		}
	}
	return c.Store.Update(func(tx *sql.Tx) error {
		var n int
		if tx.QueryRow(`SELECT COUNT(*) FROM uploads WHERE chat=? AND entry=?`, chat, entry).Scan(&n); n == 0 {
			return nil // taken back in the meantime
		}
		if problem != "" {
			return failUpload(tx, chat, entry, problem)
		}
		_, err := tx.Exec(`UPDATE uploads SET state='sent' WHERE chat=? AND entry=?`, chat, entry)
		touch(tx, chat)
		return err
	})
}

func failUpload(tx *sql.Tx, chat, entry, problem string) error {
	tx.Exec(`UPDATE uploads SET state='failed' WHERE chat=? AND entry=?`, chat, entry)
	_, err := tx.Exec(`UPDATE entries SET failed=? WHERE chat=? AND id=?`, problem, chat, entry)
	touch(tx, chat)
	return err
}

// carried lists the files of one message.
func (c *Client) carried(chat, entry string) (files []Attachment) {
	var body string
	c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT body FROM entries WHERE chat=? AND id=?`, chat, entry).Scan(&body)
	})
	var b Body
	json.Unmarshal([]byte(body), &b)
	files, _ = b.files()
	return
}

func (c *Client) uploadOne(ctx context.Context, ch *chatRow, entry string, a Attachment, tell func(Progress)) (problem string, err error) {
	path := c.kept(ch.ID, a)
	f, err := os.Open(path)
	if err != nil {
		return "The file is no longer here.", nil
	}
	defer f.Close()
	limit, straight, err := c.takesFiles(ctx, ch.Server)
	switch {
	case err == nil && a.straight() && straight:
		// It goes when someone opens it.
		tell(Progress{Message: entry, File: a.ref, Done: a.Size, Total: a.Size})
		return "", nil
	case err != nil:
		return "", err
	case limit == 0:
		return "Files don’t work in this chat yet.", nil
	case a.Size > limit:
		return "This file is too large.", nil
	}
	var at proto.FileProgress
	if err := c.in(ctx, ch, "POST", "/files", proto.BeginFile{ID: a.ID, Size: a.Size}, &at); err != nil {
		if c.refusedThirdPartyRotated(ctx, ch, err) {
			return "", errOffline
		}
		if refusal(err) == proto.ErrDeviceRemoved {
			return "", err
		}
		if c.refused(ctx, ch, err) {
			return "", context.Canceled // no longer in the chat, so nothing waits
		}
		return fileRefusal(err)
	}
	plain := make([]byte, proto.PieceBytes)
	for n := at.Next; n < proto.Pieces(a.Size); n++ {
		from := int64(n) * proto.PieceBytes
		k, err := f.ReadAt(plain, from)
		if err != nil && err != io.EOF || int64(k) != min(proto.PieceBytes, a.Size-from) {
			return "The file changed before it could be sent.", nil
		}
		sealed, err := proto.SealPiece(a.Key, ch.ID, a.ID, n, a.Size, plain[:k])
		if err != nil {
			return "", err
		}
		// Renews the claim, and stops if the message was taken back.
		if !c.claim(ch.ID, entry) {
			return "", context.Canceled
		}
		sent := func(part int64) {
			tell(Progress{Message: entry, File: a.ref, Done: min(from+part, from+int64(k)), Total: a.Size})
		}
		if _, err := c.piece(ctx, ch, "PUT", "/files/"+a.ID, n, sealed, sent); err != nil {
			if c.refusedThirdPartyRotated(ctx, ch, err) {
				return "", errOffline
			}
			return fileRefusal(err)
		}
	}
	tell(Progress{Message: entry, File: a.ref, Done: a.Size, Total: a.Size})
	return "", nil
}

// fileRefusal sorts what went wrong into something to say, or something to
// wait out. A refusal about the seat itself is for the next sync to settle.
func fileRefusal(err error) (problem string, again error) {
	switch refusal(err) {
	case proto.ErrFilesFull:
		return "There’s no room for more files right now. Try again in a day or two.", nil
	case proto.ErrChatFilesFull:
		return "This chat has all the files it can hold. The oldest go after 30 days.", nil
	case proto.ErrTooLarge:
		return "This file is too large.", nil
	case proto.ErrDeviceRemoved:
		return "", err
	case proto.ErrBadRequest, proto.ErrConflict, proto.ErrForbidden:
		return "The server refused this.", nil
	}
	if errors.Is(err, context.Canceled) {
		return "", err
	}
	return "", errOffline
}

// takesFiles asks a server how large a file it takes, and whether it passes
// larger ones on. One from before files takes none.
func (c *Client) takesFiles(ctx context.Context, server string) (limit int64, straight bool, err error) {
	h, err := c.health(ctx, server)
	return h.Files, h.Straight, err
}

// health asks a server what it can do.
func (c *Client) health(ctx context.Context, server string) (h proto.Health, err error) {
	c.mu.Lock()
	h, known := c.takes[server]
	c.mu.Unlock()
	if known {
		return h, nil
	}
	if err := c.call(ctx, "GET", server, "/v1/health", "", nil, &h); err != nil {
		return proto.Health{}, errOffline
	}
	c.learnDeletes(server, h)
	if h.Files > 0 && h.Straight && h.Groups > 0 && h.Invitations > 0 && h.Deletes > 0 && h.Pictures > 0 && h.Icons > 0 && h.Art > 0 { // otherwise look again next time, as it may be updated
		c.mu.Lock()
		c.takes[server] = h
		c.mu.Unlock()
	}
	return h, nil
}

// pieceTime is how long one piece may take each way.
const pieceTime = 2 * time.Minute

// piece moves one sealed piece, and tries again if the connection drops.
func (c *Client) piece(ctx context.Context, ch *chatRow, method, at string, n int, sealed []byte, moved func(int64)) (got []byte, err error) {
	for try := range 3 {
		if try > 0 {
			select {
			case <-ctx.Done():
				return nil, ctx.Err()
			case <-time.After(time.Duration(try) * 700 * time.Millisecond):
			}
		}
		if got, err = c.pieceOnce(ctx, ch, method, at, n, sealed, moved); err != errOffline {
			return got, err
		}
	}
	return nil, err
}

// counted reports how far a body has been read.
type counted struct {
	r     io.Reader
	n     int64
	moved func(int64)
}

func (c *counted) Read(p []byte) (int, error) {
	k, err := c.r.Read(p)
	c.n += int64(k)
	c.moved(c.n)
	return k, err
}

func (c *Client) pieceOnce(ctx context.Context, ch *chatRow, method, at string, n int, sealed []byte, moved func(int64)) ([]byte, error) {
	pctx, cancel := context.WithTimeout(ctx, pieceTime)
	defer cancel()
	var body io.Reader
	if sealed != nil {
		body = &counted{r: bytes.NewReader(sealed), moved: moved}
	}
	req, err := http.NewRequestWithContext(pctx, method, ch.Server+"/v1/chats/"+ch.ID+at+"/"+strconv.Itoa(n), body)
	if err != nil {
		return nil, errOffline
	}
	if sealed != nil {
		req.ContentLength = int64(len(sealed))
		req.Header.Set("Content-Type", "application/octet-stream")
	}
	bearer := c.chatBearer(ch)
	req.Header.Set("Authorization", "Bearer "+bearer)
	if ch.Epoch != "" {
		req.Header.Set(proto.EpochHeader, ch.Epoch)
	}
	hc := *c.HTTP
	hc.Timeout = 0 // the context above is longer
	res, err := hc.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errOffline
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		b, _ := io.ReadAll(io.LimitReader(res.Body, 4096))
		var pe proto.Error
		if json.Unmarshal(b, &pe) != nil || pe.Code == "" || res.StatusCode >= 500 {
			return nil, errOffline
		}
		if pe.Code == proto.ErrDeviceRemoved && c.isCurrentDeviceBearer(ch.Server, bearer) {
			_ = c.wipeLocal(nil)
		}
		return nil, &pe
	}
	var from io.Reader = io.LimitReader(res.Body, proto.PieceBytes+proto.PieceExtra+1)
	if sealed == nil {
		from = &counted{r: from, moved: moved}
	}
	b, err := io.ReadAll(from)
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errOffline
	}
	return b, nil
}

// carryOn sends a chat's files that nobody is sending, and reports whether
// that settled any message.
func (c *Client) carryOn(ctx context.Context, chat string) (any bool) {
	for _, u := range c.waitingUploads() {
		if u[0] != chat {
			continue
		}
		if c.upload(ctx, u[0], u[1], nil) != nil {
			return
		}
		any = true
	}
	return
}

// waitingUploads lists the messages whose files nobody is sending.
func (c *Client) waitingUploads() (out [][2]string) {
	c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT u.chat, u.entry FROM uploads u JOIN chats c ON c.id=u.chat WHERE c.state IN ('active','leaving') AND u.state='waiting' AND u.lease<=? ORDER BY u.rowid`, c.now())
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var u [2]string
			rows.Scan(&u[0], &u[1])
			out = append(out, u)
		}
		return rows.Err()
	})
	return
}

// uploadAgain puts a message's files back in line when the server turns out
// not to have them any more. That happens when they waited there too long, or
// the server was restored in between. After a few rounds it gives up.
func uploadAgain(tx *sql.Tx, chat, entry string) error {
	var tries int
	if tx.QueryRow(`SELECT tries FROM uploads WHERE chat=? AND entry=?`, chat, entry).Scan(&tries) != nil || tries >= 3 {
		return failUpload(tx, chat, entry, "The server refused this.")
	}
	_, err := tx.Exec(`UPDATE uploads SET state='waiting', lease=0, owner='', tries=tries+1 WHERE chat=? AND entry=?`, chat, entry)
	touch(tx, chat)
	return err
}

// waitingMessage finds a message of this installation's that has not gone.
func (c *Client) waitingMessage(ref, message string) (*chatRow, string, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, "", err
	}
	id, err := c.messageID(ch.ID, message)
	if err != nil {
		return nil, "", err
	}
	var sent bool
	c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT pos IS NOT NULL FROM entries WHERE chat=? AND id=?`, ch.ID, id).Scan(&sent)
	})
	if sent {
		return nil, "", fail("already_sent", "That message has already been sent.")
	}
	return ch, id, nil
}

// Retry sends a message again that could not be sent. One whose files are still
// waiting is sent now, whoever was sending them.
func (c *Client) Retry(ctx context.Context, ref, message string) (*Message, error) {
	ch, id, err := c.waitingMessage(ref, message)
	if err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		var failed string
		if err := tx.QueryRow(`SELECT failed FROM entries WHERE chat=? AND id=?`, ch.ID, id).Scan(&failed); err != nil {
			return err
		}
		tx.Exec(`UPDATE entries SET failed='' WHERE chat=? AND id=?`, ch.ID, id)
		res, err := tx.Exec(`UPDATE uploads SET state='waiting', tries=0, lease=0, owner='' WHERE chat=? AND entry=? AND state<>'sent'`, ch.ID, id)
		if err != nil {
			return err
		}
		touch(tx, ch.ID)
		if n, _ := res.RowsAffected(); n > 0 || failed == "" {
			return nil // its files go first, or it is still on its way
		}
		return enqueue(tx, ch.ID, opPost, id)
	})
	if err != nil {
		return nil, err
	}
	c.Sync(ctx, ch.ID)
	return c.message(ch.ID, id)
}

// TakeBack deletes a message that has not gone, and its files. Once a message
// is sent it is everybody's. What was waiting for its files goes now.
func (c *Client) TakeBack(ctx context.Context, ref, message string) error {
	ch, id, err := c.waitingMessage(ref, message)
	if err != nil {
		return err
	}
	files := c.carried(ch.ID, id)
	if err := c.Store.Update(func(tx *sql.Tx) error {
		if err := dropWaiting(tx, ch.ID, id); err != nil {
			return err
		}
		_, err := tx.Exec(`DELETE FROM entries WHERE chat=? AND id=? AND pos IS NULL`, ch.ID, id)
		return err
	}); err != nil {
		return err
	}
	c.dropFiles(ch.ID, files)
	c.Sync(ctx, ch.ID)
	return nil
}

// messageID resolves a message by ID or the start of one.
func (c *Client) messageID(chat, ref string) (id string, err error) {
	n := 0
	c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT id FROM entries WHERE chat=? AND kind='message' AND substr(id, 1, ?)=?`, chat, len(ref), ref)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			rows.Scan(&id)
			n++
		}
		return rows.Err()
	})
	if n != 1 || len(ref) < 4 {
		return "", errNoMessage
	}
	return id, nil
}

// found is a file someone asked for, and what is needed to get it.
type found struct {
	ch      *chatRow
	message string
	from    string
	mine    bool
	at      int64
	sent    bool
	a       Attachment
}

// find looks up the files of a message. which is empty for all of them, or a
// file's number, its ID or its name.
func (c *Client) findFiles(ctx context.Context, ref, message, which string) (out []found, err error) {
	ch, err := c.Find(ref)
	if err != nil {
		return nil, err
	}
	id, err := c.messageID(ch.ID, message)
	if err != nil { // it may have just arrived
		c.Sync(ctx, ch.ID)
		if id, err = c.messageID(ch.ID, message); err != nil {
			return nil, err
		}
	}
	m, err := c.message(ch.ID, id)
	if err != nil {
		return nil, err
	}
	files := c.carried(ch.ID, id)
	if len(files) == 0 {
		return nil, fail("no_files", "That message has no files.")
	}
	from, mine := "them", false
	if m.From != nil {
		from, mine = m.From.Name, m.From.Mine
	}
	number, _ := strconv.Atoi(which)
	for i, a := range files {
		if which == "" || a.ref == which || number == i+1 && len(which) < 4 || a.Name == which {
			out = append(out, found{ch, id, from, mine, m.At, m.Pos > 0, a})
		}
	}
	if len(out) == 0 {
		return nil, fail("no_file", "That message has no such file. Give its number, its name or its ID.")
	}
	return out, nil
}

// Fetch brings a message's files to this computer, where a copy stays. It
// asks the server only for what is not here yet. With to, each is also copied
// into that folder under its own name, next to whatever is there.
func (c *Client) Fetch(ctx context.Context, ref, message, which, to string, tell func(Progress)) ([]File, error) {
	wanted, err := c.findFiles(ctx, ref, message, which)
	if err != nil {
		return nil, err
	}
	if to != "" {
		if st, err := os.Stat(to); err != nil || !st.IsDir() {
			return nil, fail("no_folder", "There is no folder at that path.")
		}
	}
	var out []File
	for _, f := range wanted {
		path, err := c.fetch(ctx, f, steady(tell))
		if err != nil {
			return nil, err
		}
		v := c.fileView(f.ch.ID, f.a, f.at, f.sent)
		if to != "" {
			if v.Path, err = saveCopy(path, to, f.a.Name); err != nil {
				return nil, fail("not_saved", "Hilltop couldn’t save "+f.a.Name+" there.")
			}
		}
		out = append(out, v)
	}
	return out, nil
}

func (c *Client) fetch(ctx context.Context, f found, tell func(Progress)) (string, error) {
	if path := c.kept(f.ch.ID, f.a); path != "" {
		return path, nil
	}
	if c.Local {
		return "", fail("not_here", "That file isn’t on this computer yet.")
	}
	if f.ch.State != Active {
		return "", fail(f.ch.State, stateText(f.ch.State))
	}
	again := fail("file_gone", "Ask "+f.from+" to send it again.")
	get := c.download
	if f.a.straight() {
		get = c.receive
	}
	path, err := get(ctx, f, tell)
	if refusal(err) == proto.ErrRestored { // put the chat right first
		c.Sync(ctx, f.ch.ID)
		if f.ch, err = c.active(f.ch.ID); err == nil {
			path, err = get(ctx, f, tell)
		}
	}
	var told *Error
	switch code := refusal(err); {
	case err == nil:
		return path, nil
	case errors.As(err, &told):
		return "", err
	case code == proto.ErrFileGone && !f.a.straight():
		return "", again
	case code == proto.ErrNobody && f.mine:
		return "", fail("nobody", "The other computer isn’t connected. Try again later.")
	case code == proto.ErrNobody:
		return "", fail("nobody", f.from+" isn’t connected. Try again later.")
	case code == proto.ErrDayFull:
		return "", fail("day_full", "The server has passed on all it can today. Try again tomorrow.")
	case code == proto.ErrDeviceRemoved:
		return "", accountRefusal(err)
	case code == proto.ErrRemoved || code == proto.ErrLeft:
		return "", fail(code, stateText(code))
	case errors.Is(err, errDamaged):
		return "", fail("file_damaged", "This file arrived damaged, so it wasn’t kept. Ask "+f.from+" to send it again.")
	}
	return "", fail("offline", "Hilltop couldn’t get this file. Check your connection and try again.")
}

var errDamaged = errors.New("damaged")

func (c *Client) download(ctx context.Context, f found, tell func(Progress)) (string, error) {
	tmp, err := c.staging(f.ch.ID)
	if err != nil {
		return "", errNoRoomHere
	}
	defer os.RemoveAll(tmp)
	dst, err := os.OpenFile(filepath.Join(tmp, "kept", f.a.Name), os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return "", errNoRoomHere
	}
	defer dst.Close()
	h := sha256.New()
	for n := range proto.Pieces(f.a.Size) {
		from := int64(n) * proto.PieceBytes
		sealed, err := c.piece(ctx, f.ch, "GET", "/files/"+f.a.ID, n, nil, func(part int64) {
			tell(Progress{Message: f.message, File: f.a.ref, Done: min(from+part, f.a.Size), Total: f.a.Size})
		})
		if err != nil {
			return "", err
		}
		plain, err := proto.OpenPiece(f.a.Key, f.ch.ID, f.a.ID, n, f.a.Size, sealed)
		if err != nil {
			return "", errDamaged
		}
		h.Write(plain)
		if _, err := dst.Write(plain); err != nil {
			return "", errNoRoomHere
		}
	}
	// The sender signed the message that names this hash. A match means these
	// are the bytes they sent, whoever else holds the key.
	if !bytes.Equal(h.Sum(nil), f.a.SHA256) {
		return "", errDamaged
	}
	if dst.Close() != nil {
		return "", errNoRoomHere
	}
	path, err := c.settleFile(tmp, f.ch.ID, f.a)
	if err != nil {
		return "", errNoRoomHere
	}
	c.Store.Update(func(tx *sql.Tx) error { touch(tx, f.ch.ID); return nil })
	return path, nil
}

// saveCopy writes a copy into a folder someone chose, and never over anything.
func saveCopy(path, dir, name string) (string, error) {
	ext := filepath.Ext(name)
	stem := strings.TrimSuffix(name, ext)
	for n := 1; n < 10000; n++ {
		to := filepath.Join(dir, name)
		if n > 1 {
			to = filepath.Join(dir, fmt.Sprintf("%s %d%s", stem, n, ext))
		}
		err := copyFile(to, path)
		if os.IsExist(err) {
			continue
		}
		if err == nil {
			err = os.Chmod(to, 0644)
		}
		if err == nil {
			err = markDownloaded(to)
		}
		if err != nil {
			os.Remove(to)
			return "", err
		}
		return to, nil
	}
	return "", os.ErrExist
}

// Preview is a fresh copy of a picture for an app to draw. Nothing in it but
// the pixels comes from the sender.
type Preview struct {
	File   string `json:"file"`
	Path   string `json:"path"`
	Width  int    `json:"width"`
	Height int    `json:"height"`
	// Original is the file itself, for saving or opening. Nothing draws it.
	Original string `json:"original"`
}

// Preview fetches a picture if it is not here and gives a copy to show: a
// small one for the chat, or a large one to look at closely.
func (c *Client) Preview(ctx context.Context, ref, message, which string, large bool, tell func(Progress)) (*Preview, error) {
	if p, err := c.linkPicture(ref, message, which); p != nil || err != nil {
		return p, err
	}
	wanted, err := c.findFiles(ctx, ref, message, which)
	if err != nil {
		return nil, err
	}
	f := wanted[0]
	if !f.a.isPicture() {
		return nil, errNoPicture
	}
	path, err := c.fetch(ctx, f, steady(tell))
	if err != nil {
		return nil, err
	}
	name := "small"
	if large {
		name = "large"
	}
	place := c.place(f.ch.ID, f.a)
	for _, ext := range []string{".png", ".jpg"} {
		made := filepath.Join(place, name+ext)
		if b, err := os.ReadFile(made); err == nil {
			if info, err := picture.Look(b); err == nil {
				return &Preview{f.a.ref, made, info.Width, info.Height, path}, nil
			}
		}
	}
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, errNoPicture
	}
	made, err := picture.Render(b, large)
	if err != nil {
		return nil, errNoPicture
	}
	out := &Preview{f.a.ref, filepath.Join(place, name+"."+made.Extension), made.Width, made.Height, path}
	if err := writeWhole(out.Path, made.Data); err != nil {
		return nil, errNoRoomHere
	}
	return out, nil
}

var errNoPicture = fail("no_picture", "This picture can’t be shown.")
