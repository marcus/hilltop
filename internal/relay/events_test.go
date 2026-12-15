package relay

import (
	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/storage"
	"testing"
)

func TestGroupEventsUseOnlyAdmittedSlotsAndCommittedChanges(t *testing.T) {
	s := Service{Store: storage.File{Dir: t.TempDir() + "/relay"}}
	id := cryptokit.ID()
	owners := []string{cryptokit.Token(), cryptokit.Token(), cryptokit.Token()}
	r := Request{Op: "group-create", Version: 2, Side: 0, ID: id, Auth: owners[0]}
	for _, v := range owners {
		r.Members = append(r.Members, cryptokit.Hash(v))
	}
	if _, e := s.Call(r); e != nil {
		t.Fatal(e)
	}
	sub := func(side int, auth string) Subscription {
		return Subscription{Version: 2, Group: true, ID: id, Side: side, Auth: auth}
	}
	if _, _, e := s.register([]Subscription{sub(1, owners[0])}); e == nil {
		t.Fatal("wrong endpoint accepted")
	}
	l, ready, e := s.register([]Subscription{sub(2, owners[0]), sub(1, owners[1]), sub(0, owners[0])})
	if e != nil || !ready.Ready || len(ready.Slots) != 2 || ready.Slots[0] != 1 || ready.Slots[1] != 2 {
		t.Fatal("incorrect membership")
	}
	r.Op = "group-send"
	r.Packet = Packet{ID: cryptokit.ID(), Data: []byte("synthetic")}
	for range 2 {
		if _, e = s.Call(r); e != nil {
			t.Fatal(e)
		}
	}
	if len(l.changes) != 1 || <-l.changes != 1 {
		t.Fatal("missing, duplicate or echoed event")
	}
	for _, op := range []string{"group-poll", "group-ack", "group-close", "group-close"} {
		r.Op = op
		if _, e = s.Call(r); e != nil {
			t.Fatal(e)
		}
	}
	if len(l.changes) != 1 || <-l.changes != 1 {
		t.Fatal("expected a single closure event")
	}
}
