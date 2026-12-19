package proto

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"

	"golang.org/x/text/unicode/norm"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// A username is for using Hilltop on a second device. It belongs to a set on
// one server, which keeps a note for it. The note holds the key that signs the
// set's next statement, so whoever can open it can change the list, and nobody
// else. docs/plans/active/devices.md has the reasons.

const (
	// ErrNoMatch answers a username with a password that isn't its own. A
	// username nobody has gets the same.
	ErrNoMatch = "no_match"
	// ErrTaken refuses a username that someone else has.
	ErrTaken = "taken"
	// ErrNoUsernames says the server can do nothing with usernames for now,
	// because its secret is missing. It comes with status 503.
	ErrNoUsernames = "no_usernames"
)

const (
	UserNoteBytes = 64 << 10 // one sealed note
	UserWays      = 16
	DocumentBytes = 2 << 20 // one sealed document, with room for thousands of chats
)

// Username puts a username into the one way it is written.
func Username(s string) (string, error) {
	if !usernames.MatchString(s) {
		return "", errors.New("a username has 3 to 30 letters from a to z, numbers, dots, dashes or underscores")
	}
	return strings.ToLower(s), nil
}

var usernames = regexp.MustCompile(`^[a-zA-Z0-9._-]{3,30}$`)

// PasswordKeys makes two things of a password: the proof to show the server, and
// the key to the note, which the server never sees. Neither gives the other. It
// takes a moment and 64 MiB. What a false server is shown is worth nothing at
// the real one, because the address goes into it.
func PasswordKeys(server, username, password string) (proof string, noteKey []byte, err error) {
	address, err := serverAddress(server)
	if err != nil {
		return "", nil, err
	}
	if username, err = Username(username); err != nil {
		return "", nil, err
	}
	if password == "" || len(password) > 4096 || !utf8.ValidString(password) {
		return "", nil, errors.New("this can't be a password")
	}
	salt := sha256.Sum256([]byte("hilltop/m1/password\n" + address + "\n" + username))
	// The same letters can be typed in more than one way, on another keyboard
	// or system. They have to come out the same.
	stretched := cryptokit.Stretch(norm.NFC.Bytes([]byte(password)), salt[:16])
	p, err := cryptokit.Expand(stretched, "hilltop/m1/password/proof")
	if err != nil {
		return "", nil, err
	}
	noteKey, err = cryptokit.Expand(stretched, "hilltop/m1/password/note")
	return hex.EncodeToString(p), noteKey, err
}

// UserNote is what a way in opens. Only devices of the set ever read it, and
// each for as long as one change takes.
type UserNote struct {
	Set  string    `json:"set"`
	N    int64     `json:"n"`              // the statement it belongs to
	Key  []byte    `json:"key"`            // 32 bytes that make the key that signs the next one
	Sets []UserSet `json:"sets"`           // this set, then every set that became part of it
	Docs []DocsKey `json:"docs"`           // the newest last
	Ways []Way     `json:"ways,omitempty"` // ways in besides the password
}

// UserSet is a set with the secret its devices share, which its seats need.
type UserSet struct {
	Set    string `json:"set"`
	Shared []byte `json:"shared"`
}

// DocsKey opens the documents of a set's devices. It changes when a device is
// removed, and K counts those changes from 1.
type DocsKey struct {
	K   int    `json:"k"`
	Key []byte `json:"key"`
}

// Way is a way in with a key pair. Its public half is enough to seal the note
// for it again. Info belongs to the kind of way. A version that doesn't know the
// kind passes it on as it is.
type Way struct {
	ID   string          `json:"id"`
	Key  []byte          `json:"key"`
	Info json.RawMessage `json:"info,omitempty"`
}

// ByPassword is the way in that always exists. It has no key pair.
const ByPassword = "password"

var ways = regexp.MustCompile(`^[a-z][a-z0-9:_-]{0,79}$`)

func noteContext(way, set string, n int64) string {
	return "hilltop/m1/note\n" + way + "\n" + set + "\n" + strconv.FormatInt(n, 10)
}

// Seal seals the note for the password and for every other way in.
func (u UserNote) Seal(passwordKey []byte) ([]SealedUserNote, error) {
	plain, err := json.Marshal(u)
	if err != nil {
		return nil, err
	}
	sealed, err := cryptokit.Seal(passwordKey, plain, noteContext(ByPassword, u.Set, u.N))
	out := []SealedUserNote{{ByPassword, sealed}}
	for _, way := range u.Ways {
		if err == nil {
			sealed, err = cryptokit.Box(way.Key, plain, noteContext(way.ID, u.Set, u.N))
			out = append(out, SealedUserNote{way.ID, sealed})
		}
	}
	return out, err
}

// OpenUserNote opens the note with the password's key. h is how far the
// statements go that came with it. The note has to be the one for the newest of
// them, with the key that signs the next.
func OpenUserNote(passwordKey []byte, h SetHead, sealed []byte) (UserNote, error) {
	plain, err := cryptokit.Open(passwordKey, sealed, noteContext(ByPassword, h.Set, h.N))
	if err != nil {
		return UserNote{}, err
	}
	return readUserNote(plain, h)
}

// UnboxUserNote opens it with the private half of another way's key.
func UnboxUserNote(way string, private []byte, h SetHead, sealed []byte) (UserNote, error) {
	plain, err := cryptokit.Unbox(private, sealed, noteContext(way, h.Set, h.N))
	if err != nil {
		return UserNote{}, err
	}
	return readUserNote(plain, h)
}

func readUserNote(plain []byte, h SetHead) (u UserNote, err error) {
	bad := errors.New("this note does not belong to the list")
	if json.Unmarshal(plain, &u) != nil || u.Set != h.Set || u.N != h.N || len(u.Key) != ed25519.SeedSize || len(u.Sets) == 0 || u.Sets[0].Set != u.Set || len(u.Docs) == 0 {
		return u, bad
	}
	if _, public := cryptokit.SigningKeyFrom(u.Key); hex.EncodeToString(public) != h.Key {
		return u, bad
	}
	return u, nil
}

// SealedUserNote is the note as one way in opens it.
type SealedUserNote struct {
	Way  string `json:"way"`
	Note []byte `json:"note"`
}

// UserChange is what belongs to a username, and comes with the statement it is
// for. Remove ends the username. The set goes on as a set of one, so the
// statement lists a single device, and that one keeps the key.
type UserChange struct {
	Statement string           `json:"statement"` // the hash of the statement's bytes
	Username  string           `json:"username"`
	Proof     string           `json:"proof,omitempty"`
	Notes     []SealedUserNote `json:"notes,omitempty"`
	Remove    bool             `json:"remove,omitempty"`
}

// ChangeUser changes a set's list and everything that belongs to its username,
// or neither. Change is the exact bytes of a UserChange. Sig is made with the key
// that signed the statement, so only whoever wrote the one can have written the
// other. Shows is as in PutStatements, and has at least what the calling device
// shows for this set.
type ChangeUser struct {
	Statement SignedStatement `json:"statement"`
	Change    []byte          `json:"change"`
	Sig       []byte          `json:"sig"`
	Shows     []string        `json:"shows,omitempty"`
}
type ChangeUserResponse struct {
	N    int64     `json:"n"`
	Had  string    `json:"had"`
	Kept *UserKept `json:"kept,omitempty"`
}

// UserKept is what the server has for a username, sealed by the server itself.
// Every device keeps the newest, and gives it back after a restore. It opens
// only for this username, set and statement. Without a username it says that the
// set's was given up.
type UserKept struct {
	Username string `json:"username,omitempty"`
	N        int64  `json:"n"`
	Box      []byte `json:"box"`
}

// OpenUser asks for the note. A device of the set also shows itself.
type OpenUser struct {
	Username string `json:"username"`
	Proof    string `json:"proof"`
}
type OpenUserResponse struct {
	Set        string            `json:"set"`
	Note       []byte            `json:"note"`
	Statements []SignedStatement `json:"statements"`
	Had        string            `json:"had"`
	Kept       *UserKept         `json:"kept"`
}

func changeMessage(b []byte) []byte { return append([]byte("hilltop/m1/change\n"), b...) }

// SignUserChange writes down a change for a statement and signs it with the key
// that signed that.
func SignUserChange(private []byte, s SignedStatement, c UserChange) (ChangeUser, error) {
	c.Statement = cryptokit.Hash(string(s.B))
	b, err := json.Marshal(c)
	if err != nil {
		return ChangeUser{}, err
	}
	sig, err := cryptokit.Sign(private, changeMessage(b))
	if err != nil {
		return ChangeUser{}, err
	}
	r := ChangeUser{Statement: s, Change: b, Sig: sig}
	_, _, err = r.Read()
	return r, err
}

// Read checks that the change belongs to the statement and is whole. Whether the
// statement may follow is for the server to say.
func (r ChangeUser) Read() (s Statement, c UserChange, err error) {
	bad := errors.New("this is not a change")
	if s, err = ReadStatement(r.Statement.B); err != nil {
		return s, c, err
	}
	by, err := hex.DecodeString(s.By)
	if err != nil || !cryptokit.Verify(by, changeMessage(r.Change), r.Sig) || json.Unmarshal(r.Change, &c) != nil || c.Statement != cryptokit.Hash(string(r.Statement.B)) || s.Into != "" {
		return s, c, bad
	}
	if name, err := Username(c.Username); err != nil || name != c.Username {
		return s, c, bad
	}
	if c.Remove {
		if c.Proof != "" || len(c.Notes) > 0 || len(s.Devices) != 1 {
			return s, c, bad
		}
		return s, c, nil
	}
	if !ValidID(c.Proof, 32) || len(c.Notes) > UserWays {
		return s, c, bad
	}
	seen := map[string]bool{}
	for _, n := range c.Notes {
		if !ways.MatchString(n.Way) || len(n.Note) == 0 || len(n.Note) > UserNoteBytes || seen[n.Way] {
			return s, c, bad
		}
		seen[n.Way] = true
	}
	if !seen[ByPassword] {
		return s, c, bad
	}
	return s, c, nil
}

// What a statement says about a device is sealed for the set's own devices.

// DeviceInfo is what the list shows of a device.
type DeviceInfo struct {
	Name  string `json:"name"`
	Kind  string `json:"kind,omitempty"` // mac, iphone and so on
	Added int64  `json:"added,omitempty"`
}

func docsContext(set, device string) string { return "hilltop/m1/docs\n" + set + "\n" + device }
func nameContext(set, device string) string { return "hilltop/m1/name\n" + set + "\n" + device }

// SealFor fills in what a statement says about a device: the current documents
// key, for that device alone, and its name, for all of them.
func (d *Device) SealFor(set string, key DocsKey, info DeviceInfo) error {
	box, err := hex.DecodeString(d.Box)
	if err != nil {
		return err
	}
	k, err := json.Marshal(key)
	if err != nil {
		return err
	}
	if d.Docs, err = cryptokit.Box(box, k, docsContext(set, d.ID)); err != nil {
		return err
	}
	name, err := json.Marshal(info)
	if err != nil {
		return err
	}
	d.Name, err = cryptokit.Seal(key.Key, name, nameContext(set, d.ID))
	return err
}

// DocsKey opens the documents key with the device's own box key.
func (d Device) DocsKey(set string, private []byte) (k DocsKey, err error) {
	plain, err := cryptokit.Unbox(private, d.Docs, docsContext(set, d.ID))
	if err == nil && (json.Unmarshal(plain, &k) != nil || len(k.Key) != 32) {
		err = errors.New("this is not a documents key")
	}
	return k, err
}

// Info opens the device's name.
func (d Device) Info(set string, key DocsKey) (i DeviceInfo, err error) {
	plain, err := cryptokit.Open(key.Key, d.Name, nameContext(set, d.ID))
	if err == nil {
		err = json.Unmarshal(plain, &i)
	}
	return i, err
}

// ForDocument is the purpose a document is sealed and signed for. The set stands
// where a chat would, the device where a seat would, and K numbers the documents
// key.
const ForDocument = "document"

// Document is what one device tells the set's others. Ver is the server's count
// when it was written, which only goes up, over all of the set's documents.
type Document struct {
	Device string `json:"device"`
	Ver    int64  `json:"ver"`
	Body   Sealed `json:"body"`
}

// PutDocument replaces the calling device's document. On is as in PutSeat.
type PutDocument struct {
	Body Sealed `json:"body"`
	On   *int64 `json:"on,omitempty"`
}
type PutDocumentResponse struct {
	Ver int64 `json:"ver"`
}

// DocumentsResponse has the documents written after a number, the oldest first.
// Count is the set's newest number. More says that some didn't fit.
type DocumentsResponse struct {
	Count     int64      `json:"count"`
	Documents []Document `json:"documents"`
	More      bool       `json:"more,omitempty"`
}

// SetChange says on a stream where a set with a username stands: its newest
// statement and the count of its documents. Gone is a refusal code.
type SetChange struct {
	N    int64  `json:"n,omitempty"`
	Docs int64  `json:"docs,omitempty"`
	Gone string `json:"gone,omitempty"`
}
