package main

import "time"

type Energy struct {
	Watts   float64 `json:"watts"`
	TodayWh float64 `json:"todayWh"`
}

type energyCollector struct {
	Collector
	history *Recorder
}

func (c energyCollector) Collect(detail bool) (*Sample, error) {
	s, err := c.Collector.Collect(detail)
	if err == nil {
		s.Energy = c.history.Live(time.Now())
	}
	return s, err
}

func (r *Recorder) Live(now time.Time) *Energy {
	y, m, d := now.Date()
	midnight := time.Date(y, m, d, 0, 0, 0, 0, now.Location()).Unix()
	r.mu.Lock()
	defer r.mu.Unlock()
	if !r.hasLast || !r.last.HasPower || now.Sub(r.at) >= maxGap {
		return nil
	}
	if r.today != midnight {
		list, err := readBuckets(r.minutesFile(), midnight)
		if err != nil {
			return nil
		}
		r.today, r.todayJ = midnight, 0
		for i := range list {
			r.todayJ += list[i].joules()
		}
	}
	joules := r.todayJ
	for i := range r.pending {
		if r.pending[i].Start >= midnight {
			joules += r.pending[i].joules()
		}
	}
	if r.cur.Start >= midnight {
		joules += r.cur.joules()
	}
	return &Energy{Watts: round1(r.last.total()), TodayWh: round1(joules / 3600)}
}

func (b *bucket) joules() float64 {
	sum := 0.0
	for _, j := range b.Joules {
		sum += j
	}
	return sum
}
