package client

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// A removal and a leaving that an older server could not carry out, with
// messages waiting behind them, go through once the server is updated.
func TestAStuckRemovalGoesThrough(t *testing.T) {
	p := newPlace(t)
	robin, sam, lee := p.person("Robin"), p.person("Sam"), p.person("Lee")
	kart := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	for _, c := range []*Client{sam, lee} {
		must(c.Join(ctx, p.invite(robin, kart, "now"), "", "", ""))
	}
	ch, leaving := must(sam.Store.Chat(kart)), must(lee.Store.Chat(kart))
	// What an older server let Sam post.
	db := must(sql.Open("sqlite", "file:"+filepath.Join(p.dir, "server.db")+"?_pragma=busy_timeout(10000)"))
	for _, seat := range []string{ch.Seat, leaving.Seat} {
		id := proto.EndID(kart, seat)
		body, _ := json.Marshal(must(sam.seal(ch, proto.ForEntry, id, []byte(`{"kind":"message","text":"hi"}`))))
		var pos int64
		if err := db.QueryRow(`UPDATE chats SET head=head+1 WHERE id=? RETURNING head`, kart).Scan(&pos); err != nil {
			t.Fatal(err)
		}
		must(db.Exec(`INSERT INTO log(chat,pos,id,kind,seat,at,body) VALUES(?,?,?,'post',?,1,?)`, kart, pos, id, ch.Seat, body))
	}
	db.Close()
	for _, c := range []*Client{robin, sam, lee} {
		c.Sync(ctx, "")
	}
	// And how it answered.
	updated := p.handler.Load()
	var before http.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, "/end") {
			http.Error(w, `{"error":"server_error"}`, 500)
			return
		}
		(*updated).ServeHTTP(w, r)
	})
	p.handler.Store(&before)
	must(robin.Remove(ctx, kart, ch.Seat))
	must(lee.Leave(ctx, kart))
	if m := must(robin.Send(ctx, kart, "", "after the removal", "")); !m.Pending {
		t.Fatal("nothing is stuck, so this shows nothing")
	}

	p.handler.Store(updated)
	for _, c := range []*Client{lee, robin, sam} {
		c.Sync(ctx, "")
	}
	if v := must(robin.Chat(kart)); v.Pending != 0 || len(v.Members) != 1 {
		t.Errorf("Robin: %d waiting, %d members", v.Pending, len(v.Members))
	}
	if got := must(sam.Chat(kart)).State; got != Removed {
		t.Errorf("Sam: %s", got)
	}
	if got := must(lee.Chat(kart)).State; got != LeftIt {
		t.Errorf("Lee: %s", got)
	}
	var said []string
	for _, m := range must(robin.Messages(kart, 0, 0, "")) {
		said = append(said, m.Text)
	}
	if got := strings.Join(said, " | "); !strings.HasSuffix(got, "hi | hi | Lee left | Sam was removed by Robin | after the removal") {
		t.Errorf("Robin reads %q", got)
	}
}
