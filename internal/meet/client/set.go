package client

import (
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// Every profile is one device, in a set of its own until somebody uses several.
// A seat is made with a credential, as it was before sets, and then given to the
// set. What this device shows takes the credential's place in the profile. An
// older version on the same profile sends that without knowing what it is, and
// goes on working.

// ownSet is this device and the set it belongs to.
type ownSet struct {
	Set        string                  `json:"set"`
	Shared     []byte                  `json:"shared"` // the set's secret
	Device     []byte                  `json:"device"` // signs what the device shows
	Box        []byte                  `json:"box"`    // opens what is sealed to it
	Next       []byte                  `json:"next"`   // signs the next statement
	Statements []proto.SignedStatement `json:"statements"`
}

// newSet works everything out from one secret.
func newSet(secret []byte) (*ownSet, error) {
	var err error
	part := func(of string) []byte {
		k, e := cryptokit.Expand(secret, "hilltop/m1/profile\n"+of)
		if e != nil {
			err = e
		}
		return k
	}
	first, firstID := cryptokit.SigningKeyFrom(part("first"))
	next, nextID := cryptokit.SigningKeyFrom(part("next"))
	device, deviceID := cryptokit.SigningKeyFrom(part("device"))
	box, boxID, e := cryptokit.KeypairFrom(part("box"))
	o := &ownSet{Set: proto.SetID(hex.EncodeToString(firstID)), Shared: part("shared"), Device: device, Box: box, Next: next}
	if err != nil || e != nil {
		return nil, fail("no_keys", "Hilltop could not make this device's keys.")
	}
	signed, err := proto.SignStatement(first, proto.Statement{Set: o.Set, N: 1, By: hex.EncodeToString(firstID), Key: hex.EncodeToString(nextID),
		Devices: []proto.Device{{ID: hex.EncodeToString(deviceID), Box: hex.EncodeToString(boxID)}}})
	o.Statements = []proto.SignedStatement{signed}
	return o, err
}

// makeSet gives a profile its set when it is first opened. A profile from before
// sets that has chats makes it from the keys to the oldest. So a copy of that
// profile, such as a backup someone goes back to, is the same device and keeps
// every chat, as it did before there were sets. Only a profile holds both keys:
// a server sees the credential, and never the seat's key.
func makeSet(s Store) error {
	if s.Config("set") != "" {
		return nil
	}
	return s.Update(func(tx *sql.Tx) error {
		var n int
		if tx.QueryRow(`SELECT COUNT(*) FROM config WHERE key='set'`).Scan(&n); n > 0 {
			return nil // another process was first
		}
		secret := cryptokit.Random(32)
		var private []byte
		var credential string
		if tx.QueryRow(`SELECT seat_private, credential FROM chats ORDER BY created, id LIMIT 1`).Scan(&private, &credential) == nil {
			secret = append(private, credential...)
		}
		o, err := newSet(secret)
		if err != nil {
			return err
		}
		b, err := json.Marshal(o)
		if err != nil {
			return err
		}
		_, err = tx.Exec(`INSERT INTO config VALUES('set', ?)`, string(b))
		return err
	})
}

// knowsSets asks a server whether seats there can belong to a set. One that says
// no is asked again each time, as it may be updated.
func (c *Client) knowsSets(ctx context.Context, server string) (bool, error) {
	c.mu.Lock()
	sets := c.sets[server]
	c.mu.Unlock()
	if sets {
		return true, nil
	}
	return c.askForSets(ctx, server)
}

func (c *Client) askForSets(ctx context.Context, server string) (bool, error) {
	var h proto.Health
	if err := c.call(ctx, "GET", server, "/v1/health", "", nil, &h); err != nil {
		return false, errOffline
	}
	c.mu.Lock()
	c.sets[server] = h.Sets > 0
	c.mu.Unlock()
	return h.Sets > 0, nil
}

// seated makes a request about a chat. The answer may mean only that the server
// doesn't know yet, or any more, whose seat this is: another process has just
// given it to the set, or the server was restored or is another version now. Then
// that is put right first and the request made once more. An app gives up a chat
// that is gone, so it believes only what the server says after that.
func (c *Client) seated(ctx context.Context, ch *chatRow, epoch string, send func() error) error {
	err := send()
	switch code := refusal(err); {
	case code == proto.ErrDeviceRemoved:
		return errOffline // it says nothing against what was sent, so that waits
	case code == proto.ErrReplaced || code == proto.ErrStatements:
	case code == proto.ErrNotFound && ch.Token != "":
	default:
		return err
	}
	sets, err := c.askForSets(ctx, ch.Server)
	switch {
	case err != nil:
	case sets:
		err = c.tie(ctx, ch, epoch)
	default:
		err = c.untie(ch)
	}
	if err != nil {
		return err
	}
	if err = send(); refusal(err) == proto.ErrReplaced || refusal(err) == proto.ErrStatements {
		return errOffline
	}
	return err
}

// tie gives a seat to this profile's set. Doing it again changes nothing.
func (c *Client) tie(ctx context.Context, ch *chatRow, epoch string) error {
	var o ownSet
	if err := json.Unmarshal([]byte(c.Store.Config("set")), &o); err != nil {
		return err
	}
	secret, err := proto.SharedAt(o.Shared, ch.Server)
	if err != nil {
		return err
	}
	shown, err := proto.Show(o.Device, o.Set, secret)
	if err != nil {
		return err
	}
	x, _ := proto.ReadShown(shown)
	sig, err := proto.SignTie(ch.SeatPrivate, x, ch.ID, ch.Seat)
	if err != nil {
		return err
	}
	put := func() error {
		return c.callAt(ctx, epoch, "PUT", ch.Server, "/v1/chats/"+ch.ID+"/seats/"+ch.Seat+"/set", shown, proto.Tie{Sig: sig}, nil)
	}
	if err = put(); refusal(err) == proto.ErrStatements {
		if err = c.callAt(ctx, epoch, "POST", ch.Server, "/v1/sets/"+o.Set+"/statements", "", proto.PutStatements{Statements: o.Statements}, nil); err == nil {
			err = put()
		}
	}
	switch refusal(err) {
	case proto.ErrNotFound, proto.ErrLeft, proto.ErrRemoved, proto.ErrRestored:
		return err // about the seat, like the same answer to anything else
	}
	if err != nil {
		return errOffline
	}
	return c.hold(ch, `token=CASE token WHEN '' THEN credential ELSE token END, credential=?`, shown+"."+ch.Seat)
}

// untie goes back to the seat's credential, for a server that was put back to a
// version from before sets. It still knows that one, and nothing else.
func (c *Client) untie(ch *chatRow) error {
	return c.hold(ch, `credential=CASE token WHEN '' THEN credential ELSE token END, token=''`)
}

// hold changes what the profile sends for a seat. It is kept apart from the
// chat's other changes, as nobody sees this one.
func (c *Client) hold(ch *chatRow, set string, args ...any) error {
	return c.Store.Update(func(tx *sql.Tx) error {
		return tx.QueryRow(`UPDATE chats SET `+set+` WHERE id=? AND seat=? RETURNING token, credential`, append(args, ch.ID, ch.Seat)...).Scan(&ch.Token, &ch.Credential)
	})
}

// takeUp looks again at chats that an older version on this profile gave up. It
// can't put right what seated does, so it takes such a chat for gone and drops
// what waited there. Here the chat is open again and all of that is back in line.
// If it really is gone, the next answer says so, and then it has no token.
func takeUp(s Store) error {
	return s.Update(func(tx *sql.Tx) error {
		for _, q := range []string{
			`INSERT OR IGNORE INTO uploads(chat, entry) SELECT chat, id FROM entries WHERE chat IN (` + givenUp + `) AND pos IS NULL AND failed='' AND instr(body, '"attachments":')>0`,
			`INSERT INTO outbox(chat, op, ref) SELECT chat, 'post', id FROM entries WHERE chat IN (` + givenUp + `) AND pos IS NULL AND failed='' AND (chat, id) NOT IN (SELECT chat, entry FROM uploads) ORDER BY rowid`,
			`INSERT INTO outbox(chat, op) SELECT id, 'seat' FROM chats WHERE id IN (` + givenUp + `)`,
			`UPDATE chats SET state='active', changed=changed+1 WHERE id IN (` + givenUp + `)`,
		} {
			if _, err := tx.Exec(q); err != nil {
				return err
			}
		}
		return nil
	})
}

const givenUp = `SELECT id FROM chats WHERE token<>'' AND state IN ('gone', 'lost')`
