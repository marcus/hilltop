package client

import (
	"strings"
	"testing"
)

func TestGroupProfiles(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	first := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.SetStatus(ctx, first, "", "🏎️ Drawing tracks"))
	must(sam.Join(ctx, p.invite(robin, first, "now"), "", "", ""))
	robin.Sync(ctx, "")
	before := must(robin.Members(first))[0]
	got := must(sam.Members(first))[0]
	if got.JoinedAt == 0 || got.JoinedAt != before.JoinedAt || got.Status != "🏎️ Drawing tracks" {
		t.Fatalf("earlier member: %+v", got)
	}
	sound := must(robin.StartIn(ctx, first, Starting{Title: "Sound", With: []string{"Sam"}}))
	must(robin.Bring(ctx, first, "Finch", ""))
	must(robin.SetStatus(ctx, first, "Finch", "Making sounds"))
	robin.Local = true
	must(robin.SetStatus(ctx, sound.ID, "", "  At lunch  "))
	must(robin.SetIcon(ctx, first, "", "bird-3"))
	robin.Local = false
	syncAll(robin, sam)
	ms := must(sam.Members(first))
	if ms[0].Status != "At lunch" || ms[1].JoinedAt == 0 || ms[1].Status != "Making sounds" || ms[2].Status != "" {
		t.Fatalf("changed: %+v", ms)
	}
	expect(t, "in Sound", must(sam.Members(sound.ID))[0].Status, "At lunch")
	if _, err := robin.SetStatus(ctx, first, "", strings.Repeat("x", 161)); code(err) != "bad_status" {
		t.Fatal(err)
	}
	must(robin.SetStatus(ctx, sound.Group, "", ""))
	syncAll(robin, sam)
	expect(t, "cleared", must(sam.Members(first))[0].Status, "")
}
