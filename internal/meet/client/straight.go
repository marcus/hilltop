package client

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"hash"
	"io"
	"os"
	"path/filepath"
	"sync/atomic"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// A file too large for the server to keep goes straight from one computer to
// another. Its message goes at once. When someone opens the file, their
// Hilltop asks the chat for it, and any computer that has it and is listening
// gives it, piece by piece. The server passes on what it can't read.

// atOnce is the most pieces on their way together. One at a time would spend
// most of it waiting for the far side. Whoever gives begins with one and adds
// one whenever a piece went quickly, so that a slow connection finishes some
// instead of being late with all.
const (
	atOnce  = 8
	quickly = 4 * time.Second
)

// stalled is how long nothing at all may come before asking again.
var stalled = 45 * time.Second

// patience is how long a transfer that had begun waits for the far side to
// come back, after sleep or a change of network.
const patience = 2 * time.Minute

func copyBytes(to, from string) error {
	src, err := os.Open(from)
	if err != nil {
		return err
	}
	defer src.Close()
	dst, err := os.OpenFile(to, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	_, err = io.Copy(dst, src)
	if e := dst.Close(); err == nil {
		err = e
	}
	if err != nil {
		os.Remove(to)
	}
	return err
}

func hashInto(h hash.Hash, path string) (int64, error) {
	f, err := os.Open(path)
	if err != nil {
		return 0, err
	}
	defer f.Close()
	return io.Copy(h, f)
}

// inHand finds the copy here of a file someone asks for.
func (c *Client) inHand(chat, file string) (a Attachment, path string) {
	if !proto.ValidID(file, 16) {
		return
	}
	var bodies []string
	c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT body FROM entries WHERE chat=? AND kind='message' AND instr(body, ?)>0`, chat, file)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var b string
			rows.Scan(&b)
			bodies = append(bodies, b)
		}
		return rows.Err()
	})
	for _, body := range bodies {
		var b Body
		json.Unmarshal([]byte(body), &b)
		files, _ := b.files()
		for _, a := range files {
			if a.ID == file && a.straight() {
				if path := c.kept(chat, a); path != "" {
					return a, path
				}
			}
		}
	}
	return
}

// give hands a file to whoever asked, if it is here and nobody else does.
func (c *Client) give(ctx context.Context, ask proto.Ask) {
	ch, err := c.Store.Chat(ask.Chat)
	if err != nil || ch.State != Active {
		return
	}
	a, path := c.inHand(ch.ID, ask.File)
	if path == "" {
		return
	}
	f, err := os.Open(path)
	if err != nil {
		return
	}
	defer f.Close()
	at := "/asks/" + ask.ID
	if c.in(ctx, ch, "POST", at+"/take", nil, nil) != nil {
		return // someone else gives it
	}
	room := roomFor(1)
	var more atomic.Int32
	inOrder(ctx, room, ask.Next, proto.Pieces(a.Size), func(ctx context.Context, n int) ([]byte, error) {
		from := int64(n) * proto.PieceBytes
		plain := make([]byte, min(proto.PieceBytes, a.Size-from))
		if _, err := f.ReadAt(plain, from); err != nil {
			return nil, err
		}
		sealed, err := proto.SealPiece(a.Key, ch.ID, a.ID, n, a.Size, plain)
		if err != nil {
			return nil, err
		}
		for {
			// It waits there until the other side is ready for this piece.
			began := time.Now()
			_, err := c.piece(ctx, ch, "PUT", at, n, sealed, func(int64) {})
			if err == nil && time.Since(began) < quickly && more.Add(1) < atOnce {
				room <- struct{}{}
			}
			if refusal(err) != proto.ErrNotYet {
				return nil, err
			}
		}
	}, func([]byte) error { return nil })
}

// roomFor lets n pieces go at once. Each takes a place and puts it back.
func roomFor(n int) chan struct{} {
	room := make(chan struct{}, atOnce)
	for range n {
		room <- struct{}{}
	}
	return room
}

// inOrder does something for each piece, as many at once as there is room for,
// and passes on what came of them one after another. It stops at the first
// that fails.
func inOrder(ctx context.Context, room chan struct{}, from, to int, do func(context.Context, int) ([]byte, error), then func([]byte) error) error {
	ctx, stop := context.WithCancel(ctx)
	defer stop()
	type result struct {
		b   []byte
		err error
	}
	line := make(chan chan result, atOnce-1)
	go func() {
		defer close(line)
		for n := from; n < to; n++ {
			select {
			case <-room:
			case <-ctx.Done():
				return
			}
			r := make(chan result, 1)
			select {
			case line <- r:
			case <-ctx.Done():
				return
			}
			go func() {
				b, err := do(ctx, n)
				room <- struct{}{}
				r <- result{b, err}
			}()
		}
	}()
	for r := range line {
		got := <-r
		if got.err != nil {
			return got.err
		}
		if err := then(got.b); err != nil {
			return err
		}
	}
	return ctx.Err()
}

// receive gets a file from whoever has it. What has come stays when it stops
// halfway, and the next try carries on from there, also in another process. Two
// at once write the same pieces in the same places.
func (c *Client) receive(ctx context.Context, f found, tell func(Progress)) (string, error) {
	folder := c.fileFolder(f.ch.ID)
	part := filepath.Join(folder, ".part-"+f.a.ref)
	if os.MkdirAll(folder, 0700) != nil {
		return "", errNoRoomHere
	}
	dst, err := os.OpenFile(part, os.O_RDWR|os.O_CREATE, 0600)
	if err != nil {
		return "", errNoRoomHere
	}
	defer dst.Close()
	next, total, h := 0, proto.Pieces(f.a.Size), sha256.New()
	if st, err := dst.Stat(); err == nil && st.Size() == f.a.Size {
		next = total
	} else if err == nil && st.Size() < f.a.Size {
		next = int(st.Size() / proto.PieceBytes)
	} else if dst.Truncate(0) != nil { // no part of this file is that long
		return "", errNoRoomHere
	}
	if _, err := io.CopyN(h, dst, min(int64(next)*proto.PieceBytes, f.a.Size)); err != nil {
		return "", errNoRoomHere
	}
	say := func() {
		tell(Progress{Message: f.message, File: f.a.ref, Done: min(int64(next)*proto.PieceBytes, f.a.Size), Total: f.a.Size})
	}
	moved := time.Time{}
	for next < total {
		var ask proto.Ask
		err := c.in(ctx, f.ch, "POST", "/asks", proto.AskFile{File: f.a.ID, Next: next}, &ask)
		if err == nil {
			say()
			var last atomic.Int64 // when any piece came
			last.Store(time.Now().UnixNano())
			err = inOrder(ctx, roomFor(atOnce), next, total, func(ctx context.Context, n int) ([]byte, error) {
				for {
					sealed, err := c.piece(ctx, f.ch, "GET", "/asks/"+ask.ID, n, nil, func(int64) {})
					if refusal(err) == proto.ErrNotYet && time.Since(time.Unix(0, last.Load())) < stalled {
						continue
					} else if err != nil {
						return nil, err
					}
					last.Store(time.Now().UnixNano())
					plain, err := proto.OpenPiece(f.a.Key, f.ch.ID, f.a.ID, n, f.a.Size, sealed)
					if err != nil {
						return nil, errDamaged
					}
					return plain, nil
				}
			}, func(plain []byte) error {
				if _, err := dst.WriteAt(plain, int64(next)*proto.PieceBytes); err != nil {
					return errNoRoomHere
				}
				h.Write(plain)
				next, moved = next+1, time.Now()
				say()
				return nil
			})
		}
		if err == nil {
			break
		}
		// The far side may be asleep or changing networks. One that never
		// answered isn't waited for.
		wait := err == errOffline
		switch refusal(err) {
		case proto.ErrNobody, proto.ErrNotYet, proto.ErrFileGone, proto.ErrLimited:
			wait = true
		}
		if !wait || ctx.Err() != nil || time.Since(moved) > patience {
			if code := refusal(err); code == proto.ErrNotYet || code == proto.ErrFileGone {
				err = &proto.Error{Code: proto.ErrNobody}
			}
			return "", err
		}
		select {
		case <-ctx.Done():
		case <-time.After(time.Second):
		}
	}
	whole := string(h.Sum(nil)) == string(f.a.SHA256)
	if dst.Close() != nil {
		return "", errNoRoomHere
	}
	if !whole {
		os.Remove(part)
		return "", errDamaged
	}
	done, err := c.settlePart(part, f.ch.ID, f.a)
	if done == "" {
		return "", err
	}
	c.Store.Update(func(tx *sql.Tx) error { touch(tx, f.ch.ID); return nil })
	return done, nil
}

func (c *Client) settlePart(part, chat string, a Attachment) (string, error) {
	tmp, err := c.staging(chat)
	if err != nil {
		return "", errNoRoomHere
	}
	defer os.RemoveAll(tmp)
	path := filepath.Join(tmp, "kept", a.Name)
	if os.Rename(part, path) != nil {
		// Another process was first, or on Windows still has it open.
		if have := c.kept(chat, a); have != "" {
			os.Remove(part)
			return have, nil
		}
		if copyFile(path, part) != nil {
			return "", errNoRoomHere
		}
		os.Remove(part)
	}
	done, err := c.settleFile(tmp, chat, a)
	if err != nil {
		return "", errNoRoomHere
	}
	return done, nil
}

// dropGiven lets go of our own copies of files sent straight, once they are as
// old as any file gets. The originals are where they always were.
func (c *Client) dropGiven() {
	chats, _ := c.Store.Chats()
	for _, ch := range chats {
		var ids []string
		c.Store.View(func(tx *sql.Tx) error {
			rows, err := tx.Query(`SELECT id FROM entries WHERE chat=? AND seat=? AND kind='message' AND at<? AND instr(body, '"attachments"')>0`,
				ch.ID, ch.Seat, c.now()-(proto.FileDays*24*time.Hour).Milliseconds())
			if err != nil {
				return err
			}
			defer rows.Close()
			for rows.Next() {
				var id string
				rows.Scan(&id)
				ids = append(ids, id)
			}
			return rows.Err()
		})
		for _, id := range ids {
			for _, a := range c.carried(ch.ID, id) {
				if a.straight() {
					c.dropFiles(ch.ID, []Attachment{a})
				}
			}
		}
	}
}
