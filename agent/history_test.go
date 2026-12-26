package main

import (
	"encoding/json"
	"math"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

type fakeMeter struct {
	next  Reading
	reads int
}

func (f *fakeMeter) Read(float64) Reading { f.reads++; return f.next }
func (f *fakeMeter) Parts() []Part {
	return []Part{{ID: "cpu", Measured: true}, {ID: "gpu", Measured: true}, {ID: "rest"}}
}

func newRecorder(t *testing.T) (*Recorder, *fakeMeter) {
	t.Helper()
	m := &fakeMeter{next: Reading{CPU: 50, Mem: 25, GPU: ptr(10.0), HasPower: true, Watts: [numParts]float64{60, 30, 0, 10}}}
	r, err := NewRecorder(m, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return r, m
}

// feed ticks every 15 seconds from start up to and including end.
func feed(r *Recorder, start, end time.Time) {
	for t := start; !t.After(end); t = t.Add(sampleEvery) {
		r.tick(t)
	}
}

func ask(t *testing.T, r *Recorder, name string, now time.Time) *History {
	t.Helper()
	series, bars := edges(name, now)
	h, err := r.history(name, now, series, bars)
	if err != nil {
		t.Fatal(err)
	}
	return h
}

func near(t *testing.T, what string, got, want, tolerance float64) {
	t.Helper()
	if math.Abs(got-want) > tolerance {
		t.Errorf("%s = %v, want %v", what, got, want)
	}
}

func (b *Bucket) wh() (sum float64) {
	for _, v := range b.Power.Wh {
		sum += v
	}
	return sum
}

func TestHistoryIntegratesPower(t *testing.T) {
	r, _ := newRecorder(t)
	start := time.Date(2026, 3, 10, 9, 50, 0, 0, time.UTC)
	end := start.Add(3 * time.Hour)
	feed(r, start, end)
	for _, name := range []string{"day", "week", "month", "year"} {
		h := ask(t, r, name, end)
		near(t, name+" energy", h.Total.wh(), 300, 0.5) // 100 W for 3 h
		near(t, name+" cpu energy", h.Total.Power.Wh["cpu"], 180, 0.5)
		near(t, name+" watts", h.Total.Power.Watts, 100, 0.05)
		near(t, name+" cpu", h.Total.CPU, 50, 0.05)
		near(t, name+" gpu", *h.Total.GPU, 10, 0.05)
		near(t, name+" secs", h.Total.Secs, 3*3600, 1)
		sum := 0.0
		for i := range h.Bars {
			sum += h.Bars[i].wh()
		}
		near(t, name+" bars", sum, 300, 0.5)
		sum = 0
		for i := range h.Series {
			sum += h.Series[i].wh()
		}
		near(t, name+" series", sum, 300, 0.5)
		if want := start.Truncate(time.Hour).Unix(); h.Since != want {
			t.Errorf("%s since = %d, want %d", name, h.Since, want)
		}
		if _, ok := h.Total.Power.Wh["system"]; ok {
			t.Error("a part this machine does not have was reported")
		}
	}
	if h := ask(t, r, "day", end); len(h.Bars) != 4 || h.Now == nil || h.Now.Watts != 100 {
		t.Errorf("bars = %d, now = %+v", len(h.Bars), h.Now)
	}
}

func TestHistorySurvivesRestart(t *testing.T) {
	r, m := newRecorder(t)
	start := time.Date(2026, 3, 10, 9, 0, 0, 0, time.UTC)
	mid := start.Add(100*time.Minute + 30*time.Second)
	feed(r, start, mid)
	r.Close()

	again, err := NewRecorder(m, r.dir)
	if err != nil {
		t.Fatal(err)
	}
	end := mid.Add(100 * time.Minute)
	feed(again, mid, end)
	for _, name := range []string{"day", "week"} {
		h := ask(t, again, name, end)
		near(t, name+" secs", h.Total.Secs, end.Sub(start).Seconds(), 1)
	}
	hours, _ := readBuckets(again.hoursFile(), 0)
	if len(hours) != 3 {
		t.Fatalf("%d hour records, want 3", len(hours))
	}
	for _, h := range hours {
		near(t, "hour secs", h.Secs, 3600, 16)
	}
}

func TestHistorySkipsGapsAndBadPower(t *testing.T) {
	r, m := newRecorder(t)
	start := time.Date(2026, 3, 10, 9, 0, 0, 0, time.UTC)
	feed(r, start, start.Add(time.Minute))
	later := start.Add(20 * time.Minute)
	feed(r, later, later.Add(time.Minute))
	if h := ask(t, r, "day", later.Add(time.Minute)); h.Total.Secs != 120 {
		t.Errorf("secs = %v, want 120", h.Total.Secs)
	}
	m.next.HasPower = false
	r.tick(later.Add(75 * time.Second))
	m.next.HasPower, m.next.Watts[partCPU] = true, 17000
	r.tick(later.Add(90 * time.Second))
	h := ask(t, r, "day", later.Add(90*time.Second))
	if h.Total.Secs != 150 || h.Total.Power.Secs != 120 || h.Total.Power.Peak != 100 {
		t.Errorf("total = %+v, power = %+v", h.Total, h.Total.Power)
	}
}

func TestHistoryBattery(t *testing.T) {
	r, m := newRecorder(t)
	start := time.Date(2026, 3, 10, 9, 0, 0, 0, time.UTC)
	m.next.Power = onBattery
	feed(r, start, start.Add(time.Hour))
	m.next.Power = onCharging
	feed(r, start.Add(time.Hour+sampleEvery), start.Add(90*time.Minute))
	b := ask(t, r, "day", start.Add(90*time.Minute)).Total.Batt
	near(t, "on battery", b.Secs, 3600, 1)
	near(t, "battery energy", b.Wh, 100, 0.2)
	near(t, "charging", b.ChargeSecs, 1800, 1)
}

func TestHistoryFileDamage(t *testing.T) {
	r, _ := newRecorder(t)
	start := time.Date(2026, 3, 10, 9, 0, 0, 0, time.UTC)
	feed(r, start, start.Add(10*time.Minute))
	r.Close()
	f, _ := os.OpenFile(r.minutesFile(), os.O_APPEND|os.O_WRONLY, 0)
	f.Write([]byte{1, 2, 3}) // a torn write
	f.Close()
	if err := appendBuckets(r.minutesFile(), []bucket{{Start: start.Unix() + 6000, Secs: 60}}); err != nil {
		t.Fatal(err)
	}
	list, err := readBuckets(r.minutesFile(), 0)
	if err != nil || len(list) != 12 || list[11].Start != start.Unix()+6000 {
		t.Errorf("%d records, %v", len(list), err)
	}
	// A record of zeros, as some file systems leave after a crash.
	if _, ok := decodeBucket(make([]byte, recordSize)); ok {
		t.Error("an empty record was accepted")
	}
}

// A write that fails around an hour change must not cost any of that hour.
func TestHistoryDiskFullAtTheHour(t *testing.T) {
	r, _ := newRecorder(t)
	start := time.Date(2026, 3, 10, 9, 0, 0, 0, time.UTC)
	feed(r, start, start.Add(52*time.Minute))
	good := r.dir
	r.dir = filepath.Join(good, "missing")
	feed(r, start.Add(52*time.Minute+sampleEvery), start.Add(63*time.Minute))
	r.dir = good
	end := start.Add(70 * time.Minute)
	feed(r, start.Add(63*time.Minute+sampleEvery), end)
	hours, _ := readBuckets(r.hoursFile(), 0)
	if len(hours) != 1 {
		t.Fatalf("%d hour records, want 1", len(hours))
	}
	near(t, "hour", hours[0].Secs, 3600, 16)
	near(t, "total", ask(t, r, "week", end).Total.Secs, 4200, 1)
}

func TestHistoryPrunes(t *testing.T) {
	r, _ := newRecorder(t)
	path := r.minutesFile()
	appendBuckets(path, []bucket{{Start: 100000, Secs: 60}, {Start: 200000, Secs: 60}, {Start: 300000, Secs: 60}})
	if prune(path, 180000); countRecords(path) != 3 {
		t.Error("pruned less than a day past the limit")
	}
	if prune(path, 200000); countRecords(path) != 2 {
		t.Error("did not prune")
	}
}

func countRecords(path string) int { list, _ := readBuckets(path, 0); return len(list) }

func TestFutureRecordDoesNotStopTheLog(t *testing.T) {
	r, _ := newRecorder(t)
	start := time.Date(2026, 3, 10, 9, 0, 0, 0, time.UTC)
	appendBuckets(r.hoursFile(), []bucket{{Start: start.Unix() + 90*86400, Secs: 3600}})
	end := start.Add(2 * time.Hour)
	feed(r, start, end)
	near(t, "secs", ask(t, r, "week", end).Total.Secs, 7200, 1)
	if n := countRecords(r.hoursFile()); n != 3 {
		t.Errorf("%d hour records, want 3", n)
	}
}

func TestEdges(t *testing.T) {
	la, err := time.LoadLocation("America/Los_Angeles")
	if err != nil {
		t.Skip(err)
	}
	kathmandu, _ := time.LoadLocation("Asia/Kathmandu")
	for _, now := range []time.Time{
		time.Date(2026, 3, 8, 12, 0, 0, 0, la), // clocks go forward
		time.Date(2026, 11, 1, 1, 30, 0, 0, la),
		time.Date(2026, 12, 31, 23, 59, 59, 0, la),
		time.Date(2028, 2, 29, 0, 0, 0, 0, kathmandu),
	} {
		for name, count := range map[string]int{"day": 24, "week": 7, "month": 30, "year": 12} {
			series, bars := edges(name, now)
			if len(bars) != count+1 {
				t.Errorf("%s has %d bars", name, len(bars)-1)
			}
			for _, list := range [][]int64{series, bars} {
				for i := 1; i < len(list); i++ {
					if list[i] <= list[i-1] {
						t.Errorf("%s %v: border %d does not grow", name, now, i)
					}
				}
			}
			if series[0] != bars[0] || series[len(series)-1] != bars[len(bars)-1] {
				t.Errorf("%s: lines and bars cover different times", name)
			}
			if n := now.Unix(); n < bars[count-1] || n >= bars[count] {
				t.Errorf("%s %v: now is not in the last bar", name, now)
			}
		}
	}
	if s, _ := edges("decade", time.Now()); s != nil {
		t.Error("unknown range accepted")
	}
}

func TestHistoryEndpoint(t *testing.T) {
	r, _ := newRecorder(t)
	srv := Handler(NewHub(&fakeCollector{}), testToken, http.NotFoundHandler(), http.NotFoundHandler(), r, http.NotFoundHandler(), http.NotFoundHandler())
	get := func(query, token string) *httptest.ResponseRecorder {
		req := httptest.NewRequest("GET", "/v1/history?"+query, nil)
		req.Header.Set("Authorization", "Bearer "+token)
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, req)
		return w
	}
	for query, code := range map[string]int{"range=day": 200, "range=year&tz=America/Los_Angeles": 200, "range=eon": 400, "": 400, "range=day&tz=../etc/passwd": 400} {
		if w := get(query, testToken); w.Code != code {
			t.Errorf("%q: %d, want %d", query, w.Code, code)
		}
	}
	if w := get("range=day", "wrong"); w.Code != 401 {
		t.Errorf("no token: %d", w.Code)
	}
	var empty map[string]any
	json.Unmarshal(get("range=day", testToken).Body.Bytes(), &empty)
	if _, ok := empty["series"].([]any); !ok || empty["total"] != nil {
		t.Errorf("empty history: %v", empty)
	}
}
