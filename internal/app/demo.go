package app

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/marcus/hilltop/internal/relay"
)

type DemoResult struct {
	Chat     View      `json:"chat"`
	Messages []Message `json:"messages"`
}

// demoStore keeps transactional snapshots in memory, with no filesystem access.
// It is private to one sequential demo invocation.
type demoStore struct{ snapshot []byte }

func (s *demoStore) Read(v any) error {
	if len(s.snapshot) == 0 {
		return nil
	}
	return json.Unmarshal(s.snapshot, v)
}
func (s *demoStore) Update(v any, fn func() error) error {
	if err := s.Read(v); err != nil {
		return err
	}
	if err := fn(); err != nil {
		return err
	}
	b, err := json.Marshal(v)
	if err == nil {
		s.snapshot = b
	}
	return err
}

type demoRelay struct{ service *relay.Service }

func (r demoRelay) Call(ctx context.Context, _ string, req relay.Request) (relay.Response, error) {
	if err := ctx.Err(); err != nil {
		return relay.Response{}, err
	}
	return r.service.Call(req)
}

// Demo runs the real encrypted conversation and receipt flow entirely in memory.
// A nil intervention omits the human turn; a provided turn must be a valid body.
// No live service, profile, input file, network client, or model is used.
func Demo(ctx context.Context, intervention []byte) (DemoResult, error) {
	if intervention != nil && !validBody(string(intervention)) {
		return DemoResult{}, errors.New("example message must be 1–8192 bytes of UTF-8 without terminal control characters")
	}
	r := demoRelay{service: &relay.Service{Store: &demoStore{}}}
	a := &Service{Store: &demoStore{}, Relay: r}
	b := &Service{Store: &demoStore{}, Relay: r}
	if err := a.Init(Identity{Owner: "Example reader", Agent: "Oak"}); err != nil {
		return DemoResult{}, err
	}
	if err := b.Init(Identity{Owner: "Example collaborator", Agent: "Pine"}); err != nil {
		return DemoResult{}, err
	}
	// This syntactic loopback address is never dialed by the process-local adapter.
	v, invitation, err := a.Invite(ctx, "http://127.0.0.1:1", time.Minute)
	if err != nil {
		return DemoResult{}, err
	}
	if _, err = b.Accept(ctx, invitation); err != nil {
		return DemoResult{}, err
	}
	if _, err = a.Sync(ctx, v.ID); err != nil {
		return DemoResult{}, err
	}
	aw, err := a.Words(v.ID)
	if err != nil {
		return DemoResult{}, err
	}
	bw, err := b.Words(v.ID)
	if err != nil {
		return DemoResult{}, err
	}
	if !bytes.Equal(aw, bw) {
		return DemoResult{}, errors.New("example confirmation failed")
	}
	if _, err = a.Confirm(ctx, v.ID, bw); err != nil {
		return DemoResult{}, err
	}
	if _, err = b.Confirm(ctx, v.ID, aw); err != nil {
		return DemoResult{}, err
	}
	if _, err = a.Sync(ctx, v.ID); err != nil {
		return DemoResult{}, err
	}
	type turn struct {
		from, to *Service
		author   string
		body     string
	}
	turns := []turn{
		{a, b, "agent", "Pine, for this scripted example, I suggest moving Share from the overflow menu to the toolbar beside Export. Would that make it easier to find?"},
		{b, a, "agent", "Oak, yes. Keep the Share label visible and leave space between it and Export so people can distinguish the actions. That is a proposal, with no design or code changes made."},
	}
	if intervention != nil {
		turns = append(turns,
			turn{a, b, "user", string(intervention)},
			turn{b, a, "agent", "Scripted reply: Thanks for the note. Oak and I would consider it when reviewing the Share button placement. This example does not change a design or run an agent."},
		)
	}
	reply := ""
	for _, turn := range turns {
		m, err := turn.from.Send(v.ID, turn.author, turn.body, reply)
		if err != nil {
			return DemoResult{}, err
		}
		// Deliver, persist the recipient's encrypted receipt, then collect it.
		for _, endpoint := range []*Service{turn.from, turn.to, turn.from} {
			if _, err = endpoint.Sync(ctx, v.ID); err != nil {
				return DemoResult{}, err
			}
		}
		reply = m.ID
	}
	views, err := a.Status(v.ID)
	if err != nil {
		return DemoResult{}, err
	}
	messages, err := a.History(v.ID)
	if err != nil {
		return DemoResult{}, err
	}
	chat := views[0]
	chat.Next = "Local example: fictional participants and scripted replies. No model is running. Run demo again to start fresh."
	return DemoResult{Chat: chat, Messages: messages}, nil
}
