package server

import (
	"crypto/ecdh"
	"database/sql"
	"net/http"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// An invitation is a link left for one account, sealed to its contact key. It
// lives exactly as long as the link is open. The database sees to that itself,
// because a link ends in many ways: used, revoked, expired, with its maker's
// seat or device or account, with the chat, or in a restore.
//
// A link that was left for someone is theirs alone. It closes when a newer one
// takes its place and when they come in another way, so that a device which
// hasn't heard can't let them in a second time.
//
// An account with a contact key is open to invitations. ignored has the chats
// that can't ask an account again, until it comes in some other way.
const invitationSchema = `
CREATE TABLE IF NOT EXISTS invitations(id TEXT PRIMARY KEY, account_id TEXT NOT NULL, from_account TEXT NOT NULL, chat TEXT NOT NULL, box BLOB NOT NULL, at INTEGER NOT NULL, UNIQUE(account_id, chat));
CREATE TABLE IF NOT EXISTS ignored(account_id TEXT NOT NULL, chat TEXT NOT NULL, PRIMARY KEY(account_id, chat));
CREATE TRIGGER IF NOT EXISTS invitations_link_ended AFTER UPDATE OF state ON links WHEN NEW.state<>'open' BEGIN DELETE FROM invitations WHERE id=NEW.id; END;
CREATE TRIGGER IF NOT EXISTS invitations_link_gone AFTER DELETE ON links BEGIN DELETE FROM invitations WHERE id=OLD.id; END;
CREATE TRIGGER IF NOT EXISTS invitations_joined AFTER INSERT ON seats WHEN NEW.account_id<>'' BEGIN
  UPDATE links SET state='revoked', note=NULL WHERE state='open' AND id IN (SELECT id FROM invitations WHERE account_id=NEW.account_id AND chat=NEW.chat); DELETE FROM ignored WHERE account_id=NEW.account_id AND chat=NEW.chat; END;
CREATE TRIGGER IF NOT EXISTS invitations_claimed AFTER UPDATE OF account_id ON seats WHEN NEW.account_id<>'' BEGIN
  UPDATE links SET state='revoked', note=NULL WHERE state='open' AND id IN (SELECT id FROM invitations WHERE account_id=NEW.account_id AND chat=NEW.chat); DELETE FROM ignored WHERE account_id=NEW.account_id AND chat=NEW.chat; END;
CREATE TRIGGER IF NOT EXISTS invitations_chat_gone AFTER DELETE ON chats BEGIN DELETE FROM ignored WHERE chat=OLD.id; END;
CREATE TRIGGER IF NOT EXISTS invitations_account_gone AFTER DELETE ON accounts BEGIN
  DELETE FROM invitations WHERE account_id=OLD.id OR from_account=OLD.id; DELETE FROM ignored WHERE account_id=OLD.id; END;
CREATE TRIGGER IF NOT EXISTS invitations_came AFTER INSERT ON invitations BEGIN UPDATE accounts SET invitations_rev=invitations_rev+1 WHERE id=NEW.account_id; END;
CREATE TRIGGER IF NOT EXISTS invitations_went AFTER DELETE ON invitations BEGIN UPDATE accounts SET invitations_rev=invitations_rev+1 WHERE id=OLD.account_id; END;
`

// InvitationStore is what Store does for invitations by username.
type InvitationStore interface {
	FindUser(cred string, r proto.FindUser) (proto.FoundUser, error)
	// SendInvitation returns the account to tell, if it is to hear of it. Whoever
	// invited isn't told when it isn't.
	SendInvitation(chat, cred string, r proto.SendInvitation, now int64) (accountID string, push []PushTarget, err error)
	Invitations(bearer string, now int64) (proto.InvitationsResponse, error)
	PutInvitations(bearer string, r proto.PutInvitations, now int64) (accountID string, err error)
	IgnoreInvitation(bearer, id string, now int64) (accountID string, err error)
	// Invited is the account a link was left for, or empty.
	Invited(link string) (accountID string)
	InvitationsRev(accountID string) int64
}

func migrateInvitations(db *sql.DB) error {
	for _, stmt := range []string{
		`ALTER TABLE accounts ADD COLUMN contact BLOB`,
		`ALTER TABLE accounts ADD COLUMN contact_chosen INTEGER NOT NULL DEFAULT 0`,
		`ALTER TABLE accounts ADD COLUMN invitations_rev INTEGER NOT NULL DEFAULT 1`,
		`ALTER TABLE device_push ADD COLUMN tag TEXT NOT NULL DEFAULT ''`,
		invitationSchema,
	} {
		if _, err := db.Exec(stmt); err != nil && !strings.Contains(err.Error(), "duplicate column") {
			return err
		}
	}
	return nil
}

func validContact(key []byte) bool {
	_, err := ecdh.X25519().NewPublicKey(key)
	return err == nil
}

// invitable finds an account that is open to invitations. Nobody by that name
// and not open are the same query and the same answer.
func invitable(tx *sql.Tx, username, chat string) (accountID string, contact []byte, err error) {
	if tx.QueryRow(`SELECT id, contact FROM accounts WHERE username=? AND contact IS NOT NULL`, username).Scan(&accountID, &contact) != nil {
		return "", nil, refuse(proto.ErrNoUser)
	}
	var in bool
	if err := tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM seats WHERE chat=? AND account_id=? AND state='in')`, chat, accountID).Scan(&in); err != nil {
		return "", nil, err
	}
	if in {
		return "", nil, refuse(proto.ErrAlreadyIn)
	}
	return accountID, contact, nil
}

// inviter is the seat that invites someone to a chat, which needs an account.
func inviter(tx *sql.Tx, chat, cred string) (seat, error) {
	s, err := member(tx, chat, cred)
	if err == nil {
		err = mayBring(tx, chat, s.id)
	}
	if err == nil && s.accountID == "" {
		err = refuse(proto.ErrForbidden)
	}
	if err == nil && inGroup(tx, chat).group != "" {
		err = refuse(proto.ErrBadRequest) // a link leads to the group
	}
	return s, err
}

func (d *DB) FindUser(cred string, r proto.FindUser) (res proto.FoundUser, err error) {
	err = d.tx(func(tx *sql.Tx) (err error) {
		if _, err = inviter(tx, r.Chat, cred); err != nil {
			return err
		}
		_, res.Contact, err = invitable(tx, r.Username, r.Chat)
		return err
	})
	return
}

func (d *DB) SendInvitation(chat, cred string, r proto.SendInvitation, now int64) (accountID string, push []PushTarget, err error) {
	if !proto.ValidID(r.ID, 16) || len(r.Box) == 0 || len(r.Box) > NoteBytes {
		return "", nil, refuse(proto.ErrBadRequest)
	}
	err = d.tx(func(tx *sql.Tx) error {
		s, err := inviter(tx, chat, cred)
		if err != nil {
			return err
		}
		to, _, err := invitable(tx, r.Username, chat)
		if err != nil {
			return err
		}
		var by, history, state string
		var expires int64
		if tx.QueryRow(`SELECT made_by, history, state, expires FROM links WHERE id=? AND chat=?`, r.ID, chat).Scan(&by, &history, &state, &expires) != nil || by != s.id || history == "seat" {
			return refuse(proto.ErrBadRequest)
		}
		if state != "open" || now >= expires {
			return linkRefusal(state)
		}
		// From here on everything looks the same to whoever invites.
		var done bool
		if err := tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM ignored WHERE account_id=?1 AND chat=?2) OR EXISTS(SELECT 1 FROM invitations WHERE id=?3)`, to, chat, r.ID).Scan(&done); err != nil || done {
			return err
		}
		if _, err := tx.Exec(`UPDATE links SET state='revoked', note=NULL WHERE state='open' AND id IN (SELECT id FROM invitations WHERE account_id=? AND chat=?)`, to, chat); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE chats SET rev=rev+1 WHERE id=?`, chat); err != nil {
			return err
		}
		if _, err := tx.Exec(`INSERT INTO invitations(id,account_id,from_account,chat,box,at) VALUES(?,?,?,?,?,?)`, r.ID, to, s.accountID, chat, r.Box, now); err != nil {
			return err
		}
		accountID = to
		push, err = pushTargets(tx, `SELECT '', '', p.device_id, p.token, p.environment, p.tag, 0 FROM device_push p JOIN devices d ON d.id=p.device_id
			WHERE p.account_id=? AND p.tag<>'' AND d.revoked_at=0`, to)
		return err
	})
	return
}

func (d *DB) Invitations(bearer string, now int64) (res proto.InvitationsResponse, err error) {
	res.Invitations = []proto.WaitingInvitation{}
	err = d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		if err := tx.QueryRow(`SELECT invitations_rev, contact IS NOT NULL, contact_chosen FROM accounts WHERE id=?`, dev.accountID).Scan(&res.Rev, &res.Open, &res.Chosen); err != nil {
			return err
		}
		rows, err := tx.Query(`SELECT i.id, a.username, i.box, i.at, l.expires FROM invitations i JOIN accounts a ON a.id=i.from_account JOIN links l ON l.id=i.id
			WHERE i.account_id=? AND l.expires>? ORDER BY i.at, i.id`, dev.accountID, now)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var i proto.WaitingInvitation
			if err := rows.Scan(&i.ID, &i.Username, &i.Box, &i.At, &i.Expires); err != nil {
				return err
			}
			res.Invitations = append(res.Invitations, i)
		}
		return rows.Err()
	})
	return
}

func (d *DB) PutInvitations(bearer string, r proto.PutInvitations, now int64) (accountID string, err error) {
	if len(r.Contact) > 0 && !validContact(r.Contact) {
		return "", refuse(proto.ErrBadRequest)
	}
	err = d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		accountID = dev.accountID
		_, err = tx.Exec(`UPDATE accounts SET contact=?, contact_chosen=1, invitations_rev=invitations_rev+1 WHERE id=?`, nullableBytes(r.Contact), dev.accountID)
		return err
	})
	return
}

func (d *DB) IgnoreInvitation(bearer, id string, now int64) (accountID string, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		accountID = dev.accountID
		// It may have ended already, and its link still says which chat it was.
		if _, err := tx.Exec(`INSERT OR IGNORE INTO ignored(account_id,chat) SELECT ?1, chat FROM links l WHERE id=?2
			AND NOT EXISTS(SELECT 1 FROM seats WHERE chat=l.chat AND account_id=?1 AND state='in')`, dev.accountID, id); err != nil {
			return err
		}
		// From here on no proof opens the link. It still counts as open, since
		// closing it would tell whoever made it.
		if _, err := tx.Exec(`UPDATE links SET proof_hash='', note=NULL WHERE id IN (SELECT id FROM invitations WHERE id=? AND account_id=?)`, id, dev.accountID); err != nil {
			return err
		}
		_, err = tx.Exec(`DELETE FROM invitations WHERE id=? AND account_id=?`, id, dev.accountID)
		return err
	})
	return
}

func (d *DB) Invited(link string) (accountID string) {
	d.db.QueryRow(`SELECT account_id FROM invitations WHERE id=?`, link).Scan(&accountID)
	return
}

func (d *DB) InvitationsRev(accountID string) (rev int64) {
	d.db.QueryRow(`SELECT invitations_rev FROM accounts WHERE id=?`, accountID).Scan(&rev)
	return
}

// --- HTTP handlers ---

// invitationsChanged tells an account's devices to look again.
func (s *Server) invitationsChanged(accountID string) {
	if accountID != "" {
		s.hub.notifyAccount(accountID, proto.AccountChange{InvitationsRev: s.Store.InvitationsRev(accountID)})
	}
}

// askedTooMuch counts a username against the account that asks, whatever the
// answer is going to be.
func (s *Server) askedTooMuch(r *http.Request) error {
	accountID, _, _, _, err := s.Store.WatchAccount(credential(r))
	if err == nil && s.overKey("usernames "+accountID, UsernamesPerHour, time.Hour, true) {
		err = refuse(proto.ErrLimited)
	}
	return err
}

func (s *Server) findUser(w http.ResponseWriter, r *http.Request) {
	var req proto.FindUser
	err := s.read(w, r, RequestBytes, &req)
	if err == nil {
		err = s.askedTooMuch(r)
	}
	var res proto.FoundUser
	if err == nil {
		res, err = s.Store.FindUser(credential(r), req)
	}
	s.reply(w, res, err)
}

func (s *Server) sendInvitation(w http.ResponseWriter, r *http.Request) {
	var req proto.SendInvitation
	err := s.read(w, r, RequestBytes, &req)
	if err == nil {
		err = s.askedTooMuch(r)
	}
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	accountID, push, err := s.Store.SendInvitation(r.PathValue("chat"), credential(r), req, s.now())
	s.reply(w, struct{}{}, err)
	if err == nil {
		s.invitationsChanged(accountID)
		s.Push.Send(push)
	}
}

func (s *Server) invitations(w http.ResponseWriter, r *http.Request) {
	res, err := s.Store.Invitations(credential(r), s.now())
	s.reply(w, res, err)
}

func (s *Server) putInvitations(w http.ResponseWriter, r *http.Request) {
	var req proto.PutInvitations
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	accountID, err := s.Store.PutInvitations(credential(r), req, s.now())
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	s.invitations(w, r)
	s.invitationsChanged(accountID)
}

func (s *Server) ignoreInvitation(w http.ResponseWriter, r *http.Request) {
	accountID, err := s.Store.IgnoreInvitation(credential(r), r.PathValue("id"), s.now())
	s.reply(w, struct{}{}, err)
	if err == nil {
		s.invitationsChanged(accountID)
	}
}
