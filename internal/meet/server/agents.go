package server

import (
	"database/sql"
	"strings"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// An agent on a computer of its own has a seat of its own, and leaves with its
// human. Its client says that the seat is an agent's. Whose it is, invited_by
// says: whoever made its link, or let in the agent that did. That is all the
// server knows about agents.

func migrateAgents(db *sql.DB) error {
	for _, stmt := range []string{
		`ALTER TABLE seats ADD COLUMN agent INTEGER NOT NULL DEFAULT 0`,
		// The seat whose ending brought this one along.
		`ALTER TABLE log ADD COLUMN after TEXT NOT NULL DEFAULT ''`,
		// The seat that went on for the one that ended here, for a replay.
		`ALTER TABLE log ADD COLUMN goes_on TEXT NOT NULL DEFAULT ''`,
	} {
		if _, err := db.Exec(stmt); err != nil && !strings.Contains(err.Error(), "duplicate column") {
			return err
		}
	}
	return nil
}

// agentsOf are the seats in a chat of the agents that belong to a person's seat.
// Whose they are is kept in the group's first chat. An agent has none, because
// one that it brought belongs to the same person.
func agentsOf(tx *sql.Tx, x groupChat, person string) (seats []string, err error) {
	first := x.id
	if x.group != "" {
		first = x.group
	}
	rows, err := tx.Query(`WITH RECURSIVE a(id) AS (
		SELECT id FROM seats WHERE chat=?1 AND id=?2 AND agent=0
		UNION SELECT s.id FROM seats s JOIN a ON s.invited_by=a.id WHERE s.chat=?1 AND s.agent=1
	) SELECT s.id FROM a JOIN seats s ON s.chat=?3 AND s.id=a.id WHERE s.state='in' AND s.id<>?2 ORDER BY s.joined`, first, person, x.id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		seats = append(seats, id)
	}
	return seats, rows.Err()
}

// humanOf is the seat of the person an agent's seat belongs to, the other way
// round from agentsOf. It is empty for a person's own, and for an agent that
// nobody in the group let in: its human may have signed in and given up that
// seat before the log said where they went on.
func humanOf(tx *sql.Tx, x groupChat, seat string) (human string) {
	first := x.id
	if x.group != "" {
		first = x.group
	}
	tx.QueryRow(`WITH RECURSIVE up(id, by, agent) AS (
		SELECT id, invited_by, agent FROM seats WHERE chat=?1 AND id=?2
		UNION SELECT s.id, s.invited_by, s.agent FROM seats s JOIN up ON s.id=up.by WHERE s.chat=?1 AND up.agent=1
	) SELECT up.id FROM up JOIN seats s ON s.chat=?1 AND s.id=up.id WHERE up.agent=0 AND up.id<>?2 AND s.state='in'`, first, seat).Scan(&human)
	return
}

// endAgents ends the seats of a person's agents, after the person's own has
// ended, and adds them to c. by is who ended that.
func endAgents(tx *sql.Tx, x groupChat, person, by string, at int64, c Change) (Change, error) {
	agents, err := agentsOf(tx, x, person)
	if err != nil {
		return c, err
	}
	for _, a := range agents {
		if c.Deleted {
			break
		}
		who := by
		if by == person {
			who = a
		}
		ended, more, why := c.Ended, c.More, c.Reason
		if c, err = endOne(tx, x, a, who, person, nil, at); err != nil {
			return c, err
		}
		if c.Ended, c.More = append(ended, c.Ended...), append(more, c.More...); !c.Deleted && why != "" {
			c.Reason = why
		}
	}
	return c, nil
}

// giveUp ends a seat of someone who stays on another seat of theirs, which gets
// their agents, and what that one can't do they can't either. The log says so,
// since a restored server may have to do it over.
func giveUp(tx *sql.Tx, chat, seat, in string, sig []byte, at int64) (c Change, err error) {
	if !proto.ValidID(in, 32) {
		return c, refuse(proto.ErrBadRequest)
	}
	if _, err := tx.Exec(`UPDATE seats SET invited_by=?1, only_chat=MAX(only_chat, n.limited), only_chat_at=CASE WHEN n.limited>only_chat THEN MAX(?4, only_chat_at+1) ELSE only_chat_at END
		FROM (SELECT only_chat AS limited FROM seats WHERE chat=?2 AND id=?1 AND state='in') n WHERE chat=?2 AND invited_by=?3 AND agent=1 AND id<>?1`, in, chat, seat, at); err != nil {
		return c, err
	}
	if c, err = end(tx, chat, seat, seat, sig, at); err != nil {
		return c, err
	}
	_, err = tx.Exec(`UPDATE log SET goes_on=? WHERE chat=? AND seat=? AND kind='left'`, in, chat, seat)
	return c, err
}
