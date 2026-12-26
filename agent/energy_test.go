package main

import (
	"testing"
	"time"
)

func TestLiveEnergy(t *testing.T) {
	r, m := newRecorder(t)
	if r.Live(time.Now()) != nil {
		t.Fatal("energy before the first reading")
	}
	midnight := time.Date(2026, 3, 10, 0, 0, 0, 0, time.UTC)
	now := midnight.Add(2 * time.Hour)
	feed(r, midnight.Add(-3*time.Hour), now)
	near(t, "watts", r.Live(now).Watts, 100, 0)
	near(t, "today", r.Live(now).TodayWh, 200, 0.5)
	feed(r, now.Add(sampleEvery), now.Add(time.Hour))
	now = now.Add(time.Hour)
	near(t, "later", r.Live(now).TodayWh, 300, 0.5)
	r.Close()
	near(t, "after a flush", r.Live(now).TodayWh, 300, 0.5)
	again, err := NewRecorder(m, r.dir)
	if err != nil {
		t.Fatal(err)
	}
	feed(again, now, now.Add(time.Hour))
	near(t, "after a restart", again.Live(now.Add(time.Hour)).TodayWh, 400, 1)
	if again.Live(now.Add(2*time.Hour)) != nil {
		t.Error("a stale reading is still shown as live")
	}
	next := midnight.Add(24 * time.Hour)
	feed(again, next, next.Add(time.Hour))
	near(t, "next day", again.Live(next.Add(time.Hour)).TodayWh, 100, 0.5)
}

func TestCollectorAddsEnergy(t *testing.T) {
	r, _ := newRecorder(t)
	r.tick(time.Now().Add(-sampleEvery))
	r.tick(time.Now())
	s, err := energyCollector{&fakeCollector{}, r}.Collect(true)
	if err != nil || s.Energy == nil || s.Energy.Watts != 100 {
		t.Fatalf("%+v %v", s.Energy, err)
	}
	if s.light().Energy == nil {
		t.Error("the overview sample has no energy")
	}
}
