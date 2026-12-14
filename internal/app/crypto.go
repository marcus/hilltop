package app

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/relay"
)

func (c *Conversation) baseKey() ([]byte, error) {
	base, err := cryptokit.Derive(c.Private, c.Public[1-c.Side], c.ID+hex.EncodeToString(c.Public[0])+hex.EncodeToString(c.Public[1]))
	if err != nil || c.Invitation.Version != 2 {
		return base, err
	}
	// The private invitation entropy binds the exchange even against a mailbox
	// substituting DH keys. Only its one-way admission hash reaches the mailbox.
	return cryptokit.Expand(base, "hilltop/v2/invitation/"+c.Invitation.Token)
}
func (c *Conversation) key() ([]byte, error) {
	base, e := c.baseKey()
	if e != nil {
		return nil, e
	}
	people := [2]Identity{}
	people[c.Side] = c.Local
	people[1-c.Side] = c.Peer
	b, _ := json.Marshal(people)
	return cryptokit.Expand(base, "hilltop/v1/session/"+string(b))
}
func (c *Conversation) seal(p payload) (relay.Packet, error) {
	key, e := c.key()
	if e != nil {
		return relay.Packet{}, e
	}
	// This JSON is inside the encrypted envelope, never rendered as HTML.
	// Avoid expanding every angle bracket or ampersand into six bytes.
	var b bytes.Buffer
	enc := json.NewEncoder(&b)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(p); err != nil {
		return relay.Packet{}, err
	}
	data, e := cryptokit.Seal(key, b.Bytes(), fmt.Sprintf("%s/%d", c.ID, c.Side))
	return relay.Packet{ID: p.ID, Data: data}, e
}
func (c *Conversation) open(data []byte) (payload, error) {
	var p payload
	key, e := c.key()
	if e != nil {
		return p, e
	}
	b, e := cryptokit.Open(key, data, fmt.Sprintf("%s/%d", c.ID, 1-c.Side))
	if e != nil {
		return p, e
	}
	if json.Unmarshal(b, &p) != nil {
		return p, errors.New("invalid peer payload")
	}
	return p, nil
}
