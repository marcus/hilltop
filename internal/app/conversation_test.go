package app

import (
	"encoding/json"
	"errors"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/storage"
)

func TestConversationMentionsCatchUpAndWake(t *testing.T) {
	f := newFixture(t)
	if e := f.b.update(func(st *State) error { st.Profile.Agent = "Oak"; return nil }); e != nil {
		t.Fatal(e)
	}
	v, inv, e := f.a.InviteVersion(t.Context(), "http://127.0.0.1:8787", time.Minute, 2)
	if e != nil {
		t.Fatal(e)
	}
	id := v.ID
	if _, e = f.b.Accept(t.Context(), inv); e != nil {
		t.Fatal(e)
	}
	syncOK(t, f.a, id)
	aw, e := f.a.Words(id)
	if e != nil {
		t.Fatal(e)
	}
	bw, e := f.b.Words(id)
	if e != nil {
		t.Fatal(e)
	}
	if _, e = f.a.Confirm(t.Context(), id, bw); e != nil {
		t.Fatal(e)
	}
	if _, e = f.b.Confirm(t.Context(), id, aw); e != nil {
		t.Fatal(e)
	}
	syncOK(t, f.a, id)
	info, e := f.a.ConversationInfo(id)
	if e != nil || len(info.Agents) != 2 || info.Agents[0].Mention == info.Agents[1].Mention {
		t.Fatal("unambiguous roster", e)
	}
	var local, remote AgentInfo
	for _, a := range info.Agents {
		if a.Local {
			local = a
		} else {
			remote = a
		}
		if a.OwnerParticipant == "" {
			t.Fatal("missing owner ID")
		}
	}
	if _, e = f.a.Send(id, "user", "@Oak please look", ""); e == nil {
		t.Fatal("ambiguous bare name accepted")
	}
	if _, e = f.a.Wake(id, "enable", ""); e != nil {
		t.Fatal(e)
	}
	m, e := f.a.Send(id, "user", "("+local.Mention+"), please look", "")
	if e != nil || !reflect.DeepEqual(m.Mentions, []string{local.Participant}) {
		t.Fatal("local targeting", e)
	}
	syncOK(t, f.a, id)
	if signal, e := f.a.Wake(id, "check", ""); e != nil || signal.Wake {
		t.Fatal("local-only mention woke remote")
	}
	check, e := f.b.CheckAgent(t.Context(), id)
	if e != nil || len(check.IDs) != 0 {
		t.Fatal("other actor targeted", e)
	}
	ambient, e := f.a.Send(id, "user", "Ambient context", "")
	if e != nil {
		t.Fatal(e)
	}
	syncOK(t, f.a, id)
	check, e = f.b.CheckAgent(t.Context(), id)
	if e != nil || !reflect.DeepEqual(check.IDs, []string{ambient.ID}) {
		t.Fatal("legacy incoming-only ambient check", e)
	}
	localWork, e := f.b.Send(id, "user", remote.Mention+" same computer", "")
	if e != nil {
		t.Fatal(e)
	}
	syncOK(t, f.b, id)
	caught, e := f.b.CatchUp(t.Context(), id, "", false, nil)
	if e != nil {
		t.Fatal(e)
	}
	relevant := []string{}
	for _, m := range caught.Messages {
		if !m.Context {
			relevant = append(relevant, m.ID)
		}
		if len(m.Reads) > 0 {
			t.Fatal("catch-up invented reads")
		}
	}
	if !reflect.DeepEqual(relevant, []string{ambient.ID, localWork.ID}) {
		t.Fatal("catch-up did not include same-computer human", relevant)
	}
	overview, e := f.b.CatchUp(t.Context(), "", "", false, nil)
	if e != nil || len(overview.Conversations) != 1 || len(overview.Messages) != 0 {
		t.Fatal("expected a body-free local overview", e)
	}
	row := overview.Conversations[0]
	if row.Title == "" || row.LocalAgent != remote.Name || row.Addressed != 1 || row.Unread != 2 {
		t.Fatal("overview lost actor or mixed explicit and ambient attention")
	}
	scoped, e := f.b.CatchUp(t.Context(), id, "", false, []string{localWork.ID})
	if e != nil || len(scoped.Messages) != 1 || !scoped.Messages[0].AddressedToMe {
		t.Fatal("notice scope leaked unrelated content", e)
	}
	if _, e = f.b.Read(id, "agent", []string{localWork.ID}); e != nil {
		t.Fatal(e)
	}
	scoped, e = f.b.CatchUp(t.Context(), id, "", false, []string{localWork.ID})
	if e != nil || len(scoped.Messages) != 0 {
		t.Fatal("explicit read not respected", e)
	}
}
func TestMentionTokenBoundariesAndReservedNames(t *testing.T) {
	c := &Conversation{Side: 0, Group: &GroupState{Index: 0, Members: []GroupMember{
		{ID: "one", Person: Identity{Owner: "Robin", Agent: "Oak"}, Agents: []string{"Oak", "agents", "Two Words"}},
		{ID: "two", Person: Identity{Owner: "Sam", Agent: "Pine"}, Agents: []string{"Pine", "agent-1", "oak"}},
	}}}
	agents := c.agents()
	seen := map[string]bool{}
	for _, a := range agents {
		if seen[strings.ToLower(a.Mention)] {
			t.Fatal("duplicate token")
		}
		seen[strings.ToLower(a.Mention)] = true
		ids, e := c.resolveMentions("Hello (" + strings.ToUpper(a.Mention) + "), thanks!")
		if e != nil || !reflect.DeepEqual(ids, []string{a.Participant}) {
			t.Fatal("picker token failed", a.Mention, e)
		}
	}
	ids, e := c.resolveMentions("@agents: look here")
	if e != nil || len(ids) != 6 {
		t.Fatal("all agents", e)
	}
	for _, text := range []string{"mail@Pine.example", "https://example.test/@Pine", "x@Pine", "@Pineapple", "@Pine/path", "https://example.test/?user=@Pine", "https://example.test/#@Pine"} {
		ids, e := c.resolveMentions(text)
		if e != nil || len(ids) > 0 {
			t.Fatal("email, URL or longer token routed", text)
		}
	}
}
func TestSharedAgreementConsentAndConnectionEvidence(t *testing.T) {
	f, id := pairV2(t)
	proposal, e := f.a.Agreement(id, &AgreementText{Purpose: "Discuss the invented garden", Replies: "Mention @Oak when needed", Approval: "Ask each owner before acting"}, "")
	if e != nil {
		t.Fatal(e)
	}
	before, _ := f.a.ConversationInfo(id)
	if before.Agreement == nil || before.Agreement.Accepted != 1 || before.Agreement.Owners != 2 || !before.Agreement.AcceptedLocally {
		t.Fatal("pending proposal counts", before)
	}
	syncOK(t, f.a, id)
	syncOK(t, f.b, id)
	acceptance, e := f.b.Agreement(id, nil, proposal.ID)
	if e != nil || acceptance.AcceptsAgreement != proposal.ID || acceptance.ReplyTo != proposal.ID || len(proposal.Mentions) != 0 {
		t.Fatal(e)
	}
	if _, e = f.b.Agreement(id, nil, proposal.ID); e == nil {
		t.Fatal("duplicate acceptance")
	}
	syncOK(t, f.b, id)
	syncOK(t, f.a, id)
	agreed, _ := f.a.ConversationInfo(id)
	if agreed.Agreement.Accepted != 2 {
		t.Fatal("owner consent missing")
	}
	_, e = f.a.Agreement(id, &AgreementText{Purpose: "Revise the discussion"}, "")
	if e != nil {
		t.Fatal(e)
	}
	changed, _ := f.a.ConversationInfo(id)
	if changed.Agreement.Accepted != 1 {
		t.Fatal("revision inherited consent")
	}
	test, e := f.a.TestConnection(id)
	if e != nil || !test.ConnectionTest || test.Sent {
		t.Fatal("test should queue only", e)
	}
	syncOK(t, f.a, id)
	syncOK(t, f.b, id)
	syncOK(t, f.a, id)
	delivered, _ := f.a.ConversationInfo(id)
	if !delivered.Test.Arrived || len(delivered.Test.CheckedBy) > 0 || len(delivered.Test.ReadBy) > 0 {
		t.Fatal("sync invented agent evidence")
	}
	f.r.fail = "ack"
	// No packet needs ack on this pass; inject a new visible message to exercise a dropped sync.
	if _, e = f.a.Send(id, "user", "Another invented turn", ""); e != nil {
		t.Fatal(e)
	}
	syncOK(t, f.a, id)
	if _, e = f.b.CatchUp(t.Context(), id, "", true, []string{test.ID}); e == nil {
		t.Fatal("dropped sync succeeded")
	}
	f.r.fail = ""
	notChecked, _ := f.b.ConversationInfo(id)
	if notChecked.Agents[1].LastCheck != 0 {
		t.Fatal("failed check recorded success")
	}
	caught, e := f.b.CatchUp(t.Context(), id, "", true, []string{test.ID})
	if e != nil || len(caught.Messages) != 1 {
		t.Fatal("test catch-up", e)
	}
	syncOK(t, f.b, id)
	syncOK(t, f.a, id)
	checked, _ := f.a.ConversationInfo(id)
	if len(checked.Test.CheckedBy) != 1 || len(checked.Test.ReadBy) != 0 {
		t.Fatal("checked must not mean read")
	}
	if _, e = f.b.Read(id, "agent", []string{test.ID}); e != nil {
		t.Fatal(e)
	}
	syncOK(t, f.b, id)
	syncOK(t, f.a, id)
	read, _ := f.a.ConversationInfo(id)
	if len(read.Test.ReadBy) != 1 {
		t.Fatal("true agent read missing")
	}
}
func TestOptionalMetadataCannotPoisonMessage(t *testing.T) {
	f, id := pairV2(t)
	if e := f.a.update(func(st *State) error {
		c := st.Conversations[id]
		p, e := c.seal(payload{ID: strings.Repeat("a", 32), Kind: "message", Author: "agent", Body: "Old readable fallback", Time: f.a.now().Unix(), wireMetadata: wireMetadata{Mentions: json.RawMessage(`42`), Agreement: json.RawMessage(`{"purpose":"forged"}`), AcceptsAgreement: json.RawMessage(`[]`), ConnectionTest: raw(true)}})
		if e != nil {
			return e
		}
		c.Outbox = append(c.Outbox, p)
		return nil
	}); e != nil {
		t.Fatal(e)
	}
	syncOK(t, f.a, id)
	syncOK(t, f.b, id)
	h, e := f.b.History(id)
	if e != nil || len(h) != 1 || h[0].Agreement != nil || h[0].ConnectionTest || len(h[0].Mentions) > 0 {
		t.Fatal("bad metadata poisoned delivery or actor validation", e)
	}
}
func TestGroupAgreementArrivalOrderAndSelectedChecks(t *testing.T) {
	ss, _, id := groupFixtureWith(t, 3, true)
	info, e := ss[0].ConversationInfo(id)
	if e != nil || len(info.Agents) != 9 {
		t.Fatal(e)
	}
	overview, e := ss[0].CatchUp(t.Context(), "", "", false, nil)
	if e != nil || len(overview.Conversations) != 1 || overview.Conversations[0].Reason == "" {
		t.Fatal("ambiguous overview must be safe", e)
	}
	if _, e = ss[0].CatchUp(t.Context(), id, "", true, nil); e == nil {
		t.Fatal("ambiguous catch-up accepted")
	}
	proposals := []Message{}
	for i := 0; i < 2; i++ {
		p, e := ss[i].Agreement(id, &AgreementText{Purpose: "Invented shared workshop"}, "")
		if e != nil {
			t.Fatal(e)
		}
		proposals = append(proposals, p)
	}
	for range 3 {
		for _, s := range ss {
			syncOK(t, s, id)
		}
	}
	a, _ := ss[0].ConversationInfo(id)
	for _, s := range ss[1:] {
		b, _ := s.ConversationInfo(id)
		if b.Agreement.ID != a.Agreement.ID {
			t.Fatal("arrival order changed current version")
		}
	}
	if _, e = ss[2].Agreement(id, nil, a.Agreement.ID); e != nil {
		t.Fatal(e)
	}
	test, e := ss[0].TestConnection(id)
	if e != nil {
		t.Fatal(e)
	}
	for range 2 {
		for _, s := range ss {
			syncOK(t, s, id)
		}
	}
	bi, _ := ss[1].ConversationInfo(id)
	actor := ""
	for _, a := range bi.Agents {
		if a.Local {
			actor = a.Participant
			break
		}
	}
	if _, e = ss[1].CatchUp(t.Context(), id, actor, false, []string{test.ID}); e != nil {
		t.Fatal(e)
	}
	for range 2 {
		for _, s := range ss {
			syncOK(t, s, id)
		}
	}
	ai, _ := ss[0].ConversationInfo(id)
	if !reflect.DeepEqual(ai.Test.CheckedBy, []string{actor}) || len(ai.Test.ReadBy) != 0 {
		t.Fatal("group check evidence", ai.Test)
	}
	// Reorder the local history to prove agreement projection is independent.
	if e = ss[0].update(func(st *State) error {
		ms := st.Conversations[id].Messages
		for i, j := 0, len(ms)-1; i < j; i, j = i+1, j-1 {
			ms[i], ms[j] = ms[j], ms[i]
		}
		return nil
	}); e != nil {
		t.Fatal(e)
	}
	again, _ := ss[0].ConversationInfo(id)
	if again.Agreement.ID != a.Agreement.ID {
		t.Fatal("reordered history changed proposal")
	}
	_ = proposals
}

func TestBoundedCatchUpDoesNotClaimUnreturnedTestChecked(t *testing.T) {
	f, id := pairV2(t)
	for range 64 {
		if _, e := f.a.Send(id, "user", "A fictional earlier turn", ""); e != nil {
			t.Fatal(e)
		}
	}
	test, e := f.a.TestConnection(id)
	if e != nil {
		t.Fatal(e)
	}
	syncOK(t, f.a, id)
	syncOK(t, f.b, id)
	caught, e := f.b.CatchUp(t.Context(), id, "", false, nil)
	if e != nil || !caught.More {
		t.Fatal("bounded catch-up", e)
	}
	info, e := f.b.ConversationInfo(id)
	if e != nil || info.Test.ID != test.ID || len(info.Test.CheckedBy) != 0 {
		t.Fatal("unreturned test claimed checked", e)
	}
	for _, m := range caught.Messages {
		if m.ID == test.ID {
			t.Fatal("test was unexpectedly returned")
		}
	}
	ids := []string{}
	for _, m := range caught.Messages {
		if !m.Context {
			ids = append(ids, m.ID)
		}
	}
	if _, e = f.b.Read(id, "agent", ids); e != nil {
		t.Fatal(e)
	}
	caught, e = f.b.CatchUp(t.Context(), id, "", false, nil)
	if e != nil {
		t.Fatal(e)
	}
	info, _ = f.b.ConversationInfo(id)
	if len(info.Test.CheckedBy) != 1 {
		t.Fatal("returned test check missing")
	}
}

func TestGroupMentionTargetsExactDuplicateAgent(t *testing.T) {
	ss, _, id := groupFixtureWith(t, 3, true)
	info, e := ss[0].ConversationInfo(id)
	if e != nil {
		t.Fatal(e)
	}
	target := info.Agents[3]
	m, e := ss[0].Send(id, "user", target.Mention+", review a fictional sketch", "")
	if e != nil || !reflect.DeepEqual(m.Mentions, []string{target.Participant}) {
		t.Fatal("duplicate group agent routing", e)
	}
	for range 2 {
		for _, s := range ss {
			syncOK(t, s, id)
		}
	}
	for _, s := range ss {
		info, e := s.ConversationInfo(id)
		if e != nil {
			t.Fatal(e)
		}
		for _, a := range info.Agents {
			if !a.Local {
				continue
			}
			check, e := s.CheckAgentParticipant(t.Context(), id, a.Participant)
			if e != nil {
				t.Fatal(e)
			}
			want := []string{}
			if a.Participant == target.Participant {
				want = []string{m.ID}
			}
			if !reflect.DeepEqual(check.IDs, want) {
				t.Fatal("explicit target escaped actor selection")
			}
		}
	}
}
func TestPendingConversationInfoDoesNotInventPeer(t *testing.T) {
	f := newFixture(t)
	v, _, e := f.a.InviteVersion(t.Context(), "http://127.0.0.1:8787", time.Minute, 2)
	if e != nil {
		t.Fatal(e)
	}
	info, e := f.a.ConversationInfo(v.ID)
	if e != nil || len(info.Agents) != 1 || !info.Agents[0].Local || info.Agents[0].Name != "Oak" {
		t.Fatal("invented unknown peer", e)
	}
}

type refusedCommit struct{ storage.Store }

func (f refusedCommit) Update(v any, change func() error) error {
	return f.Store.Update(v, func() error {
		if e := change(); e != nil {
			return e
		}
		return errors.New("synthetic storage failure")
	})
}
func TestReplyNotQueuedWhenStoreRejectsCommit(t *testing.T) {
	f, id := pairV2(t)
	question, e := f.a.Send(id, "user", "Which layout?", "")
	if e != nil {
		t.Fatal(e)
	}
	f.a.Store = refusedCommit{f.a.Store}
	m, _, e := f.a.Reply(t.Context(), question.ID, id, "", "The first one.", true)
	if e == nil || m.ID != "" {
		t.Fatal("uncommitted reply reported a durable ID")
	}
}
