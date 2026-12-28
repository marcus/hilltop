package proto

import "github.com/marcus/hilltop/internal/cryptokit"

// Someone with an account can be invited by username. Whoever invites them
// makes an ordinary link and seals it to the invited account's contact key. The
// server learns which account asked which other one for which chat, and never
// the link, the title or a name.

// Refusal codes for invitations.
const (
	// ErrNoUser is one answer to two things: nobody has that username, or they
	// aren't open to invitations.
	ErrNoUser    = "no_user"
	ErrAlreadyIn = "already_in" // they have a seat in this chat
)

// FindUser asks for the key to seal an invitation to Chat to.
type FindUser struct {
	Username string `json:"username"`
	Chat     string `json:"chat"`
}

type FoundUser struct {
	Contact []byte `json:"contact"`
}

// SendInvitation leaves a link, sealed, for an account. ID is the link's.
type SendInvitation struct {
	ID       string `json:"id"`
	Username string `json:"username"`
	Box      []byte `json:"box"`
}

// InvitationNote is what is in the box.
type InvitationNote struct {
	Secret []byte `json:"secret"` // the link's
	Title  string `json:"title,omitempty"`
	From   string `json:"from"` // what whoever invites is called there
}

// InvitationBox is the context an invitation is sealed with.
func InvitationBox(link string) string { return "hilltop/m1/invitation/" + link }

// ContactKey is the private half of an account's contact key. Every device of
// the account makes it from the vault key.
func ContactKey(vaultKey []byte) []byte {
	key, _ := cryptokit.Expand(vaultKey, "hilltop/m1/contact")
	return key
}

// WaitingInvitation is one that nobody has answered. Username is the account
// that sent it, by the server's own record.
type WaitingInvitation struct {
	ID       string `json:"id"`
	Username string `json:"username"`
	Box      []byte `json:"box"`
	At       int64  `json:"at"`
	Expires  int64  `json:"expires"`
}

// RestoredInvitations is how far Rev jumps in a restore, so that it is past
// whatever a device saw since the snapshot, and the device knows why.
const RestoredInvitations = 1_000_000

// InvitationsResponse is all an account's devices show about invitations. Rev
// goes up whenever any of it changes.
type InvitationsResponse struct {
	Rev         int64               `json:"rev"`
	Open        bool                `json:"open,omitempty"`   // others can invite this account
	Chosen      bool                `json:"chosen,omitempty"` // its person has said so, or said no
	Invitations []WaitingInvitation `json:"invitations"`
}

// PutInvitations opens an account to invitations by giving its contact key, or
// closes it without one.
type PutInvitations struct {
	Contact []byte `json:"contact,omitempty"`
}
