package relay

import (
	"bytes"
	"encoding/json"
	"testing"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/storage"
)

func TestGroupAdmissionGrantFanoutAndBounds(t *testing.T) {
	for _, owners := range []int{2, 3} {
		t.Run(string(rune('0'+owners))+" owners", func(t *testing.T) { testGroupAdmission(t, owners) })
	}
}

func testGroupAdmission(t *testing.T, owners int) {
	grant := cryptokit.Token()
	s := &Service{Store: storage.File{Dir: t.TempDir() + "/private"}, Hosted: true, SenderHashes: []string{cryptokit.Hash(grant)}}
	auth := []string{cryptokit.Token(), cryptokit.Token(), cryptokit.Token()}[:owners]
	hashes := []string{}
	for _, a := range auth {
		hashes = append(hashes, cryptokit.Hash(a))
	}
	id := cryptokit.ID()
	req := Request{Version: 2, ID: id, Op: "group-create", Auth: auth[0], Members: hashes}
	if _, e := s.Call(req); e == nil {
		t.Fatal("ungranted creation allowed")
	}
	req.Grant = grant
	req.Members = hashes[:1]
	if _, e := s.Call(req); e == nil {
		t.Fatal("single owner group allowed")
	}
	req.Members = hashes
	if _, e := s.Call(req); e != nil {
		t.Fatal(e)
	}
	if _, e := s.Call(req); e != nil {
		t.Fatal("creation retry", e)
	}
	req.Grant = ""
	req.Op = "group-send"
	req.Packet = Packet{ID: cryptokit.ID(), Data: []byte("synthetic encrypted bytes")}
	if _, e := s.Call(req); e != nil {
		t.Fatal(e)
	}
	if _, e := s.Call(req); e != nil {
		t.Fatal(e)
	}
	for _, side := range []int{-1, owners} {
		bad := req
		bad.Side = side
		if _, e := s.Call(bad); e == nil {
			t.Fatal("invalid member accepted")
		}
	}
	bad := req
	bad.Side = 1
	if _, e := s.Call(bad); e == nil {
		t.Fatal("another member credential accepted")
	}
	bad = req
	bad.ID = cryptokit.ID()
	if _, e := s.Call(bad); e == nil {
		t.Fatal("cross group admission accepted")
	}
	bad = req
	bad.Version = 1
	if _, e := s.Call(bad); e == nil {
		t.Fatal("group routed to legacy protocol")
	}
	bad = req
	bad.Packet.Data = make([]byte, MaxPacket+1)
	if _, e := s.Call(bad); e == nil {
		t.Fatal("oversized packet accepted")
	}
	for side := 1; side < owners; side++ {
		poll := Request{Version: 2, ID: id, Op: "group-poll", Side: side, Auth: auth[side]}
		out, e := s.Call(poll)
		if e != nil || len(out.Packets) != 1 {
			t.Fatal("independent atomic fanout", e)
		}
		poll.Op = "group-ack"
		poll.IDs = []string{req.Packet.ID}
		if _, e = s.Call(poll); e != nil {
			t.Fatal(e)
		}
	}
	var state State
	if e := s.Store.Read(&state); e != nil {
		t.Fatal(e)
	}
	b, _ := json.Marshal(state)
	for _, a := range append(auth, grant) {
		if bytes.Contains(b, []byte(a)) {
			t.Fatal("plaintext capability persisted at relay")
		}
	}
	close := Request{Version: 2, ID: id, Op: "group-close", Side: owners - 1, Auth: auth[owners-1]}
	if _, e := s.Call(close); e != nil {
		t.Fatal(e)
	}
	req.Op = "group-poll"
	out, e := s.Call(req)
	if e != nil || !out.Closed {
		t.Fatal("guest close not shared", e)
	}
}
