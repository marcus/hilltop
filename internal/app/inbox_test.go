package app

import (
	"strings"
	"testing"
)

func TestInboxLocalLabelsAndHumanUnread(t *testing.T) {
	f, id := pairV2(t)
	title, reminder := "Synthetic project", "Synthetic guest"
	v, e := f.a.ChatLabel(id, ChatLabelInput{LocalTitle: &title, InvitationFor: &reminder})
	if e != nil || v.LocalTitle != title || v.InvitationFor != reminder || v.ID != id || v.LastActivity != 0 || v.UnreadCount != 0 {
		t.Fatal("label view", e)
	}
	for _, bad := range []string{strings.Repeat("x", 65), strings.Repeat("界", 22), "bad\nlabel", string([]byte{255})} {
		if _, e = f.a.ChatLabel(id, ChatLabelInput{LocalTitle: &bad}); e == nil {
			t.Fatal("invalid label accepted")
		}
	}
	clear := ""
	v, e = f.a.ChatLabel(id, ChatLabelInput{LocalTitle: &clear})
	if e != nil || v.LocalTitle != "" || v.InvitationFor != reminder {
		t.Fatal("omission and clearing", e)
	}
	agent, e := f.a.Send(id, "agent", "Synthetic local agent turn", "")
	if e != nil {
		t.Fatal(e)
	}
	human, e := f.a.Send(id, "user", "Synthetic human turn", agent.ID)
	if e != nil {
		t.Fatal(e)
	}
	syncOK(t, f.a, id)
	syncOK(t, f.b, id)
	av, _ := f.a.Status(id)
	bv, _ := f.b.Status(id)
	if av[0].UnreadCount != 1 || bv[0].UnreadCount != 2 || bv[0].LocalTitle != "" || bv[0].InvitationFor != "" || av[0].LastActivity != human.Time {
		t.Fatal("unread projection or label privacy")
	}
	if _, e = f.a.Read(id, "agent", []string{agent.ID}); e != nil {
		t.Fatal(e)
	}
	av, _ = f.a.Status(id)
	if av[0].UnreadCount != 1 {
		t.Fatal("agent read counted as human")
	}
	if _, e = f.a.Read(id, "user", []string{agent.ID}); e != nil {
		t.Fatal(e)
	}
	av, _ = f.a.Status(id)
	if av[0].UnreadCount != 0 {
		t.Fatal("explicit human read lost")
	}
	if e = f.b.update(func(st *State) error { st.Conversations[id].Messages[0].Canceled = true; return nil }); e != nil {
		t.Fatal(e)
	}
	bv, _ = f.b.Status(id)
	if bv[0].UnreadCount != 1 {
		t.Fatal("canceled counted as unread")
	}
}

func TestInboxBadgeRequiresReadableChat(t *testing.T) {
	for _, legacy := range []bool{true, false} {
		var f fixture
		var id string
		if legacy {
			f = newFixture(t)
			id = f.pair(t)
		} else {
			f, id = pairV2(t)
		}
		msg, err := f.a.Send(id, "agent", "A new message", "")
		if err != nil {
			t.Fatal(err)
		}
		if !legacy {
			syncOK(t, f.a, id)
			syncOK(t, f.b, id)
			syncOK(t, f.a, id)
			if _, err := f.a.Disconnect(id); err != nil {
				t.Fatal(err)
			}
		}
		views, err := f.a.Status(id)
		if err != nil || len(views) != 1 || views[0].UnreadCount != 0 || views[0].LastActivity != msg.Time {
			t.Fatalf("chat without read support has a stuck badge or lost activity (legacy=%v)", legacy)
		}
	}
}
