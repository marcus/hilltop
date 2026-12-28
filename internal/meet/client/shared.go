package client

import "math"

// Shared is what was shared in a chat and its threads: the messages with a
// picture, with any other file, and with a link in what they say now. Each list
// is newest first, and a message can be in more than one.
//
// A link is anything that looks like a web address. Whoever shows them decides
// what is one, by the rules that draw a message, and asks no site about it.
type Shared struct {
	Pictures []Message `json:"pictures"`
	Files    []Message `json:"files"`
	Links    []Message `json:"links"`
}

// carriesSQL finds messages with files by what only they have: a quote in what
// someone wrote has a backslash before it.
const carriesSQL = `kind='message' AND instr(body, '"attachments":')>0`

const saysNowSQL = `COALESCE(json_extract(` + editSQL + `, '$.text'), json_extract(body, '$.text'), '')`

// widthSQL is a picture's width, and 0 for any other file.
const widthSQL = `COALESCE(CASE type WHEN 'object' THEN json_extract(value, '$.width') END, 0)`

// sharedSQL says which messages are of a kind.
var sharedSQL = map[string]string{
	"pictures": `AND ` + carriesSQL + ` AND EXISTS (SELECT 1 FROM json_each(body, '$.attachments') WHERE ` + widthSQL + `>0) `,
	"files":    `AND ` + carriesSQL + ` AND EXISTS (SELECT 1 FROM json_each(body, '$.attachments') WHERE ` + widthSQL + `=0) `,
	// Only a message with an address in it, or one that was edited, is worth a closer look.
	"links": `AND kind='message' AND (instr(body, '://')>0 OR instr(body, 'www.')>0 OR id IN (SELECT reply_to FROM entries WHERE kind='edit'))
		AND (instr(` + saysNowSQL + `, '://')>0 OR instr(` + saysNowSQL + `, 'www.')>0) `,
}

// Shared lists what was shared before a position, up to limit messages of each
// kind, or of the one asked for. As many as the limit means there may be more.
func (c *Client) Shared(ref, as, kind string, before int64, limit int) (*Shared, error) {
	if kind != "" && sharedSQL[kind] == "" {
		return nil, fail("usage", "Ask for pictures, files or links.")
	}
	if limit <= 0 || limit > 1000 {
		limit = 50
	}
	if before <= 0 {
		before = math.MaxInt64
	}
	ch, err := c.Find(ref)
	if err != nil {
		return nil, err
	}
	out := &Shared{Pictures: []Message{}, Files: []Message{}, Links: []Message{}}
	for name, to := range map[string]*[]Message{"pictures": &out.Pictures, "files": &out.Files, "links": &out.Links} {
		if kind != "" && kind != name {
			continue
		}
		if *to, err = c.queryAs(ch, as, sharedSQL[name]+`AND pos>0 AND pos<? ORDER BY pos DESC LIMIT ?`, before, limit); err != nil {
			return nil, err
		}
	}
	return out, nil
}
