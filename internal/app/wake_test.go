package app

import "testing"

func TestWakeBaselineRetryAckDisable(t *testing.T) {
	f, id := pairV2(t)
	wake := func(action, event string) WakeSignal {
		t.Helper()
		v, err := f.a.Wake(id, action, event)
		if err != nil {
			t.Fatal(err)
		}
		return v
	}
	send := func(s *Service) {
		t.Helper()
		if _, err := s.Send(id, "agent", "synthetic task", ""); err != nil {
			t.Fatal(err)
		}
	}
	send(f.a)
	syncOK(t, f.a, id)
	if wake("check", "").Wake || wake("enable", "").Wake || wake("check", "").Wake {
		t.Fatal("baseline notified historical messages")
	}
	send(f.b)
	syncOK(t, f.b, id)
	syncOK(t, f.a, id)
	if wake("check", "").Wake {
		t.Fatal("incoming work caused sender wake")
	}
	send(f.a)
	if wake("check", "").Wake {
		t.Fatal("unsent work notified")
	}
	syncOK(t, f.a, id)
	pending, err := f.a.ConversationInfo(id)
	if err != nil || !pending.WakeEnabled || !pending.WakePending || pending.LastWakeAccepted != 0 {
		t.Fatal("newly sent message did not appear as pending before the adapter check")
	}
	one := wake("check", "")
	if !one.Wake || one.Event == "" {
		t.Fatal("new sent work not notified")
	}
	f.a = &Service{Store: f.a.Store, Relay: f.r}
	wake("enable", "") // A retry must not reset baseline or pending delivery.
	if wake("check", "") != one {
		t.Fatal("event not stable across retry/reopen")
	}
	send(f.a)
	syncOK(t, f.a, id)
	if wake("check", "") != one {
		t.Fatal("pending event changed")
	}
	if _, err := f.a.Wake(id, "ack", "unknown"); err == nil {
		t.Fatal("foreign ack accepted")
	}
	wake("ack", one.Event)
	two := wake("check", "")
	if !two.Wake || two.Event == one.Event {
		t.Fatal("new work lost while earlier event pending")
	}
	wake("ack", one.Event) // A delayed duplicate cannot acknowledge newer work.
	if wake("check", "") != two {
		t.Fatal("old ack suppressed new signal")
	}
	wake("ack", two.Event)
	wake("ack", two.Event)
	if wake("check", "").Wake {
		t.Fatal("acked event repeated")
	}
	notified, err := f.a.ConversationInfo(id)
	if err != nil || notified.WakePending || notified.LastWakeAccepted == 0 {
		t.Fatal("accepted event status is incomplete")
	}
	send(f.a)
	syncOK(t, f.a, id)
	wake("check", "")
	wake("disable", "")
	if wake("check", "").Wake {
		t.Fatal("disabled wake emitted pending work")
	}
	wake("enable", "")
	if wake("check", "").Wake {
		t.Fatal("reenable did not skip history")
	}
	if _, err := f.a.Disconnect(id); err != nil {
		t.Fatal(err)
	}
	if _, err := f.a.Wake(id, "check", ""); err == nil {
		t.Fatal("closed conversation notified")
	}
	wake("disable", "") // Can stop offline or disconnected.
	if wake("check", "").Wake {
		t.Fatal("stopped adapter did not stay inert after disconnect")
	}
}
