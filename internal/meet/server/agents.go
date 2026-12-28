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

// humanOf is the seat of the person an agent's seat belongs to, or empty for a
// person's own and for an agent that nobody let in. The other way round from
// agentsOf.
func humanOf(tx *sql.Tx, x groupChat, seat string) (human string) {
	first := x.id
	if x.group != "" {
		first = x.group
	}
	tx.QueryRow(`WITH RECURSIVE up(id, by, agent) AS (
		SELECT id, invited_by, agent FROM seats WHERE chat=?1 AND id=?2
		UNION SELECT s.id, s.invited_by, s.agent FROM seats s JOIN up ON s.id=up.by WHERE s.chat=?1 AND up.agent=1
	) SELECT id FROM up WHERE agent=0 AND id<>?2`, first, seat).Scan(&human)
	return
}

func stateIn(tx *sql.Tx, chat, seat string) (state string) {
	tx.QueryRow(`SELECT state FROM seats WHERE chat=? AND id=?`, chat, seat).Scan(&state)
	return
}

// endLeftBehind ends the places of an agent whose human has gone, for when its
// seat says only now that it is an agent's: in the group, or in unlisted chats
// of it.
func endLeftBehind(tx *sql.Tx, first, seat string, now int64) (c Change, err error) {
	c = heads(tx, first)
	x := inGroup(tx, first)
	human := humanOf(tx, x, seat)
	if x.group != "" || human == "" {
		return c, nil
	}
	leave := func(x groupChat) (Change, error) {
		return endAgents(tx, x, human, human, nextAt(tx, x.id, now), heads(tx, x.id))
	}
	if stateIn(tx, first, human) != "in" {
		return leave(x)
	}
	rows, err := tx.Query(`SELECT c.id FROM chats c JOIN seats a ON a.chat=c.id AND a.id=? AND a.state='in' JOIN seats h ON h.chat=c.id AND h.id=? AND h.state<>'in' WHERE c.grp=? AND c.open=0`, seat, human, first)
	if err != nil {
		return c, err
	}
	var chats []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return c, err
		}
		chats = append(chats, id)
	}
	if err := rows.Close(); err != nil {
		return c, err
	}
	for _, id := range chats {
		ended, err := leave(inGroup(tx, id))
		if err != nil {
			return c, err
		}
		c.More = append(c.More, ended)
	}
	return c, nil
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
// their agents. The log says so, since a restored server may have to do it over.
func giveUp(tx *sql.Tx, chat, seat, in string, sig []byte, at int64) (c Change, err error) {
	if !proto.ValidID(in, 32) {
		return c, refuse(proto.ErrBadRequest)
	}
	if _, err := tx.Exec(`UPDATE seats SET invited_by=?1 WHERE chat=?2 AND invited_by=?3 AND agent=1 AND id<>?1
		AND EXISTS(SELECT 1 FROM seats WHERE chat=?2 AND id=?1 AND state='in')`, in, chat, seat); err != nil {
		return c, err
	}
	if c, err = end(tx, chat, seat, seat, sig, at); err != nil {
		return c, err
	}
	_, err = tx.Exec(`UPDATE log SET goes_on=? WHERE chat=? AND seat=? AND kind='left'`, in, chat, seat)
	return c, err
}
