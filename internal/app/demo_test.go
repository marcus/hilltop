package app

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
)

func TestDemoRoundTripAndFreshRuns(t *testing.T) {
	ctx := context.Background()
	result, err := Demo(ctx, []byte("Keep Share visible beside Export."))
	if err != nil {
		t.Fatal(err)
	}
	if result.Chat.Status != "connected" || result.Chat.Queued != 0 || result.Chat.Messages != 4 || len(result.Messages) != 4 || !strings.Contains(result.Chat.Next, "Local example") {
		t.Fatal("example is not a complete labeled conversation")
	}
	wantNames := []string{"Oak", "Pine", "Example reader", "Pine"}
	for i, m := range result.Messages {
		if m.Name != wantNames[i] || !m.Sent || !m.Arrived || m.Canceled || m.Outgoing != (i%2 == 0) {
			t.Fatalf("message %d has wrong attribution or receipt state", i)
		}
		if i > 0 && m.ReplyTo != result.Messages[i-1].ID {
			t.Fatal("reply chain was not delivered")
		}
	}
	if result.Messages[2].Author != "user" || result.Messages[2].Body != "Keep Share visible beside Export." || !strings.HasPrefix(result.Messages[3].Body, "Scripted reply:") {
		t.Fatal("human intervention or scripted response missing")
	}
	b, err := json.Marshal(result)
	if err != nil {
		t.Fatal(err)
	}
	var decoded DemoResult
	if json.Unmarshal(b, &decoded) != nil || decoded.Chat.ID != result.Chat.ID || decoded.Messages[2].Body != result.Messages[2].Body {
		t.Fatal("example did not survive JSON roundtrip")
	}
	fresh, err := Demo(ctx, nil)
	if err != nil || fresh.Chat.ID == result.Chat.ID || len(fresh.Messages) != 2 || fresh.Chat.Messages != 2 {
		t.Fatal("repeat demo reused conversation state", err)
	}
}

func TestDemoInvalidInputAndCancellation(t *testing.T) {
	for _, body := range [][]byte{{}, []byte(" \n"), {0xff}, []byte("note\x1b[31m"), []byte(strings.Repeat("x", 8193))} {
		if _, err := Demo(context.Background(), body); err == nil {
			t.Fatal("invalid intervention accepted")
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := Demo(ctx, nil); err != context.Canceled {
		t.Fatal("canceled demo did not stop")
	}
}

func TestProfileOnlySuccessfulInitSetsLabels(t *testing.T) {
	s := &Service{Store: &demoStore{}}
	if profile, err := s.Profile(); err != nil || profile != (Identity{}) {
		t.Fatal("profile is not empty before init")
	}
	if err := s.Init(Identity{Owner: "Example reader"}); err == nil {
		t.Fatal("invalid init succeeded")
	}
	if profile, err := s.Profile(); err != nil || profile != (Identity{}) {
		t.Fatal("failed init changed profile")
	}
	want := Identity{Owner: "Example reader", Agent: "Oak"}
	if err := s.Init(want); err != nil {
		t.Fatal(err)
	}
	if err := s.Init(Identity{Owner: "Other reader", Agent: "Pine"}); err == nil {
		t.Fatal("second init succeeded")
	}
	if profile, err := s.Profile(); err != nil || profile != want {
		t.Fatal("profile labels changed")
	}
}
