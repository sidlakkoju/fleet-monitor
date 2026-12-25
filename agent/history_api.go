package main

import (
	"math"
	"net/http"
	"sort"
	"time"
)

// History answers /v1/history. Buckets without any samples are left out.
type History struct {
	V      int       `json:"v"`
	Range  string    `json:"range"`
	Start  int64     `json:"start"` // unix seconds
	End    int64     `json:"end"`
	Since  int64     `json:"since,omitempty"` // when the log begins, to the hour
	Parts  []Part    `json:"parts"`
	Now    *PowerNow `json:"now,omitempty"`
	Total  *Bucket   `json:"total,omitempty"`
	Series []Bucket  `json:"series"` // fine steps, for lines
	Bars   []Bucket  `json:"bars"`   // hours, days or months, for energy
}

type PowerNow struct {
	Watts float64    `json:"watts"`
	Power powerState `json:"power,omitempty"`
}

// Bucket covers from T to End. Averages are over the time the agent was awake
// and sampling, which is Secs.
type Bucket struct {
	T      int64       `json:"t"`
	End    int64       `json:"end"`
	Secs   float64     `json:"secs"`
	CPU    float64     `json:"cpu"`
	CPUMax float64     `json:"cpuMax"`
	Mem    float64     `json:"mem"`
	GPU    *float64    `json:"gpu,omitempty"`
	Power  *Power      `json:"power,omitempty"`
	Batt   *BatteryUse `json:"battery,omitempty"`
}

type Power struct {
	Secs  float64            `json:"secs"`  // may be shorter than the bucket's
	Watts float64            `json:"watts"` // average
	Peak  float64            `json:"peak"`  // highest 15-second average
	Wh    map[string]float64 `json:"wh"`    // by part
}

type BatteryUse struct {
	Secs       float64 `json:"secs"` // running on battery
	Wh         float64 `json:"wh"`
	ChargeSecs float64 `json:"chargeSecs"`
}

func (r *Recorder) ServeHTTP(w http.ResponseWriter, req *http.Request) {
	loc, err := zone(req)
	if err != nil {
		http.Error(w, "unknown time zone", http.StatusBadRequest)
		return
	}
	name := req.URL.Query().Get("range")
	now := time.Now()
	series, bars := edges(name, now.In(loc))
	if series == nil {
		http.Error(w, "range must be day, week, month or year", http.StatusBadRequest)
		return
	}
	h, err := r.history(name, now, series, bars)
	if err != nil {
		http.Error(w, "history unreadable", http.StatusInternalServerError)
		return
	}
	writeJSON(w, h)
}

// zone is the reader's time zone, which decides where a day starts.
func zone(req *http.Request) (*time.Location, error) {
	if tz := req.URL.Query().Get("tz"); tz != "" {
		return time.LoadLocation(tz)
	}
	return time.Local, nil
}

func (r *Recorder) history(name string, now time.Time, series, bars []int64) (*History, error) {
	start, end := bars[0], bars[len(bars)-1]
	list, err := r.load(start, now.Unix(), name == "day")
	if err != nil {
		return nil, err
	}
	h := &History{V: 1, Range: name, Start: start, End: end, Parts: r.meter.Parts(), Series: group(list, series, r.meter.Parts()), Bars: group(list, bars, r.meter.Parts())}
	if total := group(list, []int64{start, end}, h.Parts); len(total) == 1 {
		h.Total = &total[0]
	}
	if h.Since, err = r.since(); err != nil {
		return nil, err
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.hasLast && r.last.HasPower && now.Sub(r.at) < maxGap {
		h.Now = &PowerNow{Watts: round1(r.last.total()), Power: r.last.Power}
	}
	return h, nil
}

func (r *Recorder) since() (int64, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	first := int64(math.MaxInt64)
	for _, file := range []string{r.hoursFile(), r.minutesFile()} {
		list, err := readBuckets(file, 0)
		if err != nil {
			return 0, err
		}
		if len(list) > 0 {
			first = min(first, list[0].Start)
		}
	}
	for _, b := range append(r.pending[:len(r.pending):len(r.pending)], r.cur) {
		if b.Secs > 0 {
			first = min(first, b.Start)
		}
	}
	if first == math.MaxInt64 {
		return 0, nil
	}
	return first, nil
}

// edges returns the bucket borders for a range, the end included. Days and
// months follow the calendar in now's time zone, so some are 23 or 25 hours.
func edges(name string, now time.Time) (series, bars []int64) {
	y, m, d := now.Date()
	loc := now.Location()
	steps := func(from, to, step int64) (out []int64) {
		for t := from; t <= to; t += step {
			out = append(out, t)
		}
		return out
	}
	days := func(count int) (out []int64) {
		for i := 1 - count; i <= 1; i++ {
			out = append(out, time.Date(y, m, d+i, 0, 0, 0, 0, loc).Unix())
		}
		return out
	}
	switch name {
	case "day":
		end := floor(now.Unix(), 3600) + 3600
		return steps(end-86400, end, 600), steps(end-86400, end, 3600)
	case "week":
		bars = days(7)
		return steps(bars[0], bars[7], 3600), bars
	case "month":
		bars = days(30)
		return bars, bars
	case "year":
		for i := -11; i <= 1; i++ {
			bars = append(bars, time.Date(y, m+time.Month(i), 1, 0, 0, 0, 0, loc).Unix())
		}
		first := time.Unix(bars[0], 0).In(loc)
		for i := 0; ; i++ {
			t := time.Date(first.Year(), first.Month(), 1+i, 0, 0, 0, 0, loc).Unix()
			series = append(series, t)
			if t >= bars[12] {
				return series, bars
			}
		}
	}
	return nil, nil
}

func group(list []bucket, edges []int64, parts []Part) []Bucket {
	sums := make([]bucket, len(edges)-1)
	for i := range list {
		// The last edge at or before the record.
		at := sort.Search(len(edges), func(k int) bool { return edges[k] > list[i].Start }) - 1
		if at >= 0 && at < len(sums) {
			sums[at].add(&list[i])
		}
	}
	out := []Bucket{}
	for i := range sums {
		if s := &sums[i]; s.Secs > 0 {
			out = append(out, s.public(edges[i], edges[i+1], parts))
		}
	}
	return out
}

func (b *bucket) public(start, end int64, parts []Part) Bucket {
	out := Bucket{T: start, End: end, Secs: math.Round(b.Secs), CPU: round1(b.CPU / b.Secs), CPUMax: round1(b.CPUMax), Mem: round1(b.Mem / b.Secs)}
	if b.GPUSecs > 0 {
		out.GPU = ptr(round1(b.GPU / b.GPUSecs))
	}
	if b.PowerSecs > 0 {
		p := &Power{Secs: math.Round(b.PowerSecs), Peak: round1(b.PeakW), Wh: map[string]float64{}}
		joules := 0.0
		for i, id := range partIDs {
			joules += b.Joules[i]
			for _, part := range parts {
				if part.ID == id {
					p.Wh[id] = wattHours(b.Joules[i])
				}
			}
		}
		p.Watts = round1(joules / b.PowerSecs)
		out.Power = p
	}
	if b.BattSecs+b.ChargeSecs > 0 {
		out.Batt = &BatteryUse{Secs: math.Round(b.BattSecs), Wh: wattHours(b.BattJ), ChargeSecs: math.Round(b.ChargeSecs)}
	}
	return out
}

func wattHours(joules float64) float64 { return math.Round(joules/3.6) / 1000 }
