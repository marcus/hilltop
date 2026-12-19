package proto

import (
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/url"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// A set is one person's devices, kept by the server. Seats belong to a set, and
// what the set's list says is signed with a key no device keeps.
// docs/plans/active/devices.md has the reasons.

const (
	// ErrReplaced answers the credential of a seat that belongs to a set now. It
	// is sent with status 503: a version that does not know it takes that for a
	// server that is away, and keeps what it has.
	ErrReplaced = "replaced"
	// ErrStale refuses a card or marker based on something older than the latest.
	ErrStale = "stale"
	// ErrStatements asks for a set's statements: this server has none that list
	// the calling device.
	ErrStatements = "statements_needed"
	// ErrDeviceRemoved answers a device that was on the list and is not now.
	ErrDeviceRemoved = "device_removed"
)

const (
	SetDevices     = 64
	DeviceName     = 512
	DeviceDocs     = 256
	StatementBytes = 96 << 10
)

// Device is one device on the list. Its ID is its public signing key, and Box
// its public key for sealing. Name and Docs are sealed and mean nothing to a
// server.
type Device struct {
	ID   string `json:"id"`
	Box  string `json:"box"`
	Name []byte `json:"name,omitempty"`
	Docs []byte `json:"docs,omitempty"`
}

// Statement is everything that is true of a set, signed with the key that the
// statement before it names. By is the public half of that key, and Key of the
// next. Into ends the set: it has become part of another.
type Statement struct {
	Set     string   `json:"set"`
	N       int64    `json:"n"`
	Prev    string   `json:"prev,omitempty"`
	By      string   `json:"by"`
	Devices []Device `json:"devices"`
	Key     string   `json:"key,omitempty"`
	Into    string   `json:"into,omitempty"`
}

// SignedStatement carries the bytes that were signed. They are the statement:
// everyone keeps and passes on exactly these.
type SignedStatement struct {
	B []byte `json:"b"`
	S []byte `json:"s"`
}

// PutStatements brings a server the statements it may be missing, in order.
// Shows is what the calling device shows there, once for each set whose seats
// it uses. Had is the server's own word, from an earlier answer, for how far it
// had followed the set, and Kept what it had for the username. After a restore it
// learns from those what it forgot.
type PutStatements struct {
	Statements []SignedStatement `json:"statements"`
	Shows      []string          `json:"shows,omitempty"`
	Had        string            `json:"had,omitempty"`
	Kept       *UserKept         `json:"kept,omitempty"`
}
type PutStatementsResponse struct {
	N   int64  `json:"n"`
	Had string `json:"had"`
}

// StatementsResponse also brings a device that is on the list what to keep for
// the server.
type StatementsResponse struct {
	Statements []SignedStatement `json:"statements"`
	Had        string            `json:"had,omitempty"`
	Kept       *UserKept         `json:"kept,omitempty"`
}

// Tie gives a seat to the caller's set, once. Sig is the seat's.
type Tie struct {
	Sig []byte `json:"sig"`
}

type PutSeatResponse struct {
	Ver int64 `json:"ver"`
}

// SetID names a set after the public half of its first key.
func SetID(firstKey string) string { return cryptokit.Hash("hilltop/m1/set\n" + firstKey) }

// SignStatement writes a statement down and signs it.
func SignStatement(private []byte, s Statement) (SignedStatement, error) {
	if s.Devices == nil {
		s.Devices = []Device{}
	}
	b, err := json.Marshal(s)
	if err != nil {
		return SignedStatement{}, err
	}
	if _, err := ReadStatement(b); err != nil {
		return SignedStatement{}, err
	}
	sig, err := cryptokit.Sign(private, statementMessage(b))
	return SignedStatement{B: b, S: sig}, err
}

func statementMessage(b []byte) []byte { return append([]byte("hilltop/m1/statement\n"), b...) }

// ReadStatement reads a statement's bytes. There is one way to write each
// statement, and anything else is refused, so no two readers can take the same
// bytes differently.
func ReadStatement(b []byte) (s Statement, err error) {
	bad := errors.New("this is not a statement")
	if len(b) > StatementBytes || json.Unmarshal(b, &s) != nil {
		return s, bad
	}
	if again, err := json.Marshal(s); err != nil || !bytes.Equal(again, b) {
		return s, bad
	}
	if !ValidID(s.Set, 32) || !ValidID(s.By, 32) || s.N < 1 || (s.N == 1) != (s.Prev == "") || (s.N > 1 && !ValidID(s.Prev, 32)) || s.Devices == nil || len(s.Devices) > SetDevices {
		return s, bad
	}
	if s.Into != "" {
		if !ValidID(s.Into, 32) || s.Into == s.Set || s.Key != "" || len(s.Devices) > 0 {
			return s, bad
		}
		return s, nil
	}
	if !ValidID(s.Key, 32) {
		return s, bad
	}
	seen := map[string]bool{}
	for _, d := range s.Devices {
		if !ValidID(d.ID, 32) || !ValidID(d.Box, 32) || len(d.Name) > DeviceName || len(d.Docs) > DeviceDocs || seen[d.ID] {
			return s, bad
		}
		seen[d.ID] = true
	}
	return s, nil
}

// SetHead is how far somebody has followed a set. The zero value is the start.
type SetHead struct {
	Set  string
	N    int64
	Hash string // of the newest statement's bytes
	Key  string // who signs the next one
	Into string
}

// Follow checks that a statement comes right after the ones h has seen, and
// moves h on to it. From the zero head and a set's ID alone it proves the whole
// list, whoever brought it.
func (h SetHead) Follow(set string, signed SignedStatement) (Statement, SetHead, error) {
	bad := errors.New("this statement does not follow")
	s, err := ReadStatement(signed.B)
	if err != nil {
		return s, h, err
	}
	if s.Set != set || s.N != h.N+1 {
		return s, h, bad
	}
	if s.N == 1 {
		if SetID(s.By) != set {
			return s, h, bad
		}
	} else if h.Set != set || s.Prev != h.Hash || s.By != h.Key { // a set that is over names no key
		return s, h, bad
	}
	pub, err := hex.DecodeString(s.By)
	if err != nil || !cryptokit.Verify(pub, statementMessage(signed.B), signed.S) {
		return s, h, bad
	}
	return s, SetHead{Set: set, N: s.N, Hash: cryptokit.Hash(string(signed.B)), Key: s.Key, Into: s.Into}, nil
}

// SharedAt is what a set's shared secret becomes at one server. A server knows
// only its own, so what a false one is shown is worth nothing elsewhere.
func SharedAt(shared []byte, server string) (string, error) {
	address, err := serverAddress(server)
	if err != nil {
		return "", err
	}
	k, err := cryptokit.Expand(shared, "hilltop/m1/shared\n"+address)
	return hex.EncodeToString(k), err
}

// serverAddress is the one way to write down which server something is for.
func serverAddress(server string) (string, error) {
	u, err := url.Parse(server)
	if err != nil || u.Host == "" {
		return "", errors.New("a server is an address such as https://chat.example.org")
	}
	scheme, host := strings.ToLower(u.Scheme), strings.ToLower(u.Host)
	if scheme == "https" {
		host = strings.TrimSuffix(host, ":443")
	} else {
		host = strings.TrimSuffix(host, ":80")
	}
	return scheme + "://" + host + strings.TrimRight(u.Path, "/"), nil
}

// Shown is what a device shows a server: which device it is, the set whose
// seats it means to use and that set's secret there. Seat says which one.
type Shown struct{ Set, Device, Secret, Seat string }

func showMessage(set, device, secret string) []byte {
	return []byte("hilltop/m1/show\n" + set + "\n" + device + "\n" + secret)
}

// Show writes down what a device shows. It stays the same for a set and a
// server. A dot and a seat's ID after it make the credential for that seat.
func Show(private []byte, set, secret string) (string, error) {
	if len(private) != ed25519.PrivateKeySize {
		return "", errors.New("invalid signing key")
	}
	device := hex.EncodeToString(ed25519.PrivateKey(private).Public().(ed25519.PublicKey))
	sig, err := cryptokit.Sign(private, showMessage(set, device, secret))
	return set + "." + device + "." + secret + "." + base64.RawURLEncoding.EncodeToString(sig), err
}

// ReadShown checks the device's signature. Whether the device is on a list is
// for the server to say.
func ReadShown(s string) (x Shown, ok bool) {
	p := strings.Split(s, ".")
	if len(p) != 4 && len(p) != 5 {
		return x, false
	}
	x = Shown{Set: p[0], Device: p[1], Secret: p[2]}
	if len(p) == 5 {
		if x.Seat = p[4]; !ValidID(x.Seat, 32) {
			return x, false
		}
	}
	if !ValidID(x.Set, 32) || !ValidID(x.Device, 32) || !ValidID(x.Secret, 32) {
		return x, false
	}
	sig, err := base64.RawURLEncoding.Strict().DecodeString(p[3])
	pub, _ := hex.DecodeString(x.Device)
	return x, err == nil && cryptokit.Verify(pub, showMessage(x.Set, x.Device, x.Secret), sig)
}

// Owner is what a server keeps with a seat to know whose it is. Without the
// secret, which it does not keep, nobody can tell whose that is.
func (x Shown) Owner(chat string) string {
	return cryptokit.Hash("hilltop/m1/owner\n" + x.Set + "\n" + x.Secret + "\n" + chat)
}

// Mark is how one device of the set is noted in one chat, such as on a link it
// made. The set's own devices can tell which it was.
func (x Shown) Mark(device, chat string) string {
	return cryptokit.Hash("hilltop/m1/mark\n" + device + "\n" + x.Secret + "\n" + chat)
}

func tieMessage(chat, seat, owner string) []byte {
	return []byte("hilltop/m1/tie\n" + chat + "\n" + seat + "\n" + owner)
}

// SignTie is the seat's word that it belongs to whoever shows x.
func SignTie(private []byte, x Shown, chat, seat string) ([]byte, error) {
	return cryptokit.Sign(private, tieMessage(chat, seat, x.Owner(chat)))
}
func TieSigned(sig []byte, x Shown, chat, seat string) bool {
	pub, err := hex.DecodeString(seat)
	return err == nil && cryptokit.Verify(pub, tieMessage(chat, seat, x.Owner(chat)), sig)
}
