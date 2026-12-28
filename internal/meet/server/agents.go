package server

import (
	"database/sql"
	"strings"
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

// goesOn gives a person's agents to another seat of theirs, for when they give
// up this one and stay.
func goesOn(tx *sql.Tx, chat, seat, in string) error {
	_, err := tx.Exec(`UPDATE seats SET invited_by=?1 WHERE chat=?2 AND invited_by=?3 AND agent=1 AND id<>?1
		AND EXISTS(SELECT 1 FROM seats WHERE chat=?2 AND id=?1 AND state='in')`, in, chat, seat)
	return err
}
