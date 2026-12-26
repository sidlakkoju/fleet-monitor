package main

import (
	"cmp"
	"encoding/binary"
	"errors"
	"io/fs"
	"log"
	"maps"
	"math"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"time"
)

// The history log runs all the time, unlike the hub. Every sampleEvery it adds
// one reading to the current minute. Minutes are written in batches and rolled
// up into hours; days and months are added up from hours when asked for,
// because where a day starts depends on the reader's time zone.
const (
	sampleEvery = 15 * time.Second
	maxGap      = 2 * time.Minute // a longer pause is a gap, not a sample
	flushEvery  = 5               // minutes per disk write
	keepMinutes = 9 * 24 * time.Hour
	keepHours   = 800 * 24 * time.Hour
	maxWatts    = 2000 // above this a counter was reset, not read
)

// The parts a machine's power is split into. Which ones exist, and whether
// they are measured, depends on the machine (see Meter.Parts).
const (
	partCPU = iota
	partGPU
	partSystem
	partRest
	numParts
)

var partIDs = [numParts]string{"cpu", "gpu", "system", "rest"}

type Part struct {
	ID       string `json:"id"` // cpu, gpu, system or rest
	Name     string `json:"name"`
	Source   string `json:"source"`
	Measured bool   `json:"measured"` // false for an estimate
}

type powerState string

const (
	onMains    powerState = "ac"
	onBattery  powerState = "battery"
	onCharging powerState = "charging"
)

func stateOf(b *Battery) powerState {
	switch b.State {
	case "discharging":
		return onBattery
	case "charging":
		return onCharging
	}
	return onMains
}

// Reading covers the time since the previous one.
type Reading struct {
	CPU, Mem float64  // 0-100
	GPU      *float64 // 0-100, nil without a GPU
	HasPower bool
	Watts    [numParts]float64 // average
	Power    powerState        // empty on a machine without a battery
}

func (r Reading) total() float64 {
	sum := 0.0
	for _, w := range r.Watts {
		sum += w
	}
	return sum
}

// Meter reads one machine for the history log. Only the recorder's goroutine
// calls Read.
type Meter interface {
	// Read covers secs, the time since the previous call. The first result,
	// and the first after a gap, is thrown away.
	Read(secs float64) Reading
	// Parts describes the entries of Reading.Watts this machine fills in.
	Parts() []Part
}

// bucket holds sums, so any two for the same or neighbouring times can be added.
type bucket struct {
	Start           int64 // unix seconds
	Secs            float64
	CPU, Mem, GPU   float64 // percent-seconds
	GPUSecs         float64
	CPUMax          float64
	PowerSecs       float64
	Joules          [numParts]float64
	PeakW           float64
	BattSecs, BattJ float64
	ChargeSecs      float64
}

const recordSize = 4 + 4*15

func (b *bucket) fields() [15]*float64 {
	return [15]*float64{&b.Secs, &b.CPU, &b.Mem, &b.GPU, &b.GPUSecs, &b.CPUMax, &b.PowerSecs,
		&b.Joules[0], &b.Joules[1], &b.Joules[2], &b.Joules[3], &b.PeakW, &b.BattSecs, &b.BattJ, &b.ChargeSecs}
}

func (b *bucket) encode(out []byte) []byte {
	out = binary.LittleEndian.AppendUint32(out, uint32(b.Start))
	for _, f := range b.fields() {
		out = binary.LittleEndian.AppendUint32(out, math.Float32bits(float32(*f)))
	}
	return out
}

func decodeBucket(in []byte) (b bucket, ok bool) {
	b.Start = int64(binary.LittleEndian.Uint32(in))
	for i, f := range b.fields() {
		*f = float64(math.Float32frombits(binary.LittleEndian.Uint32(in[4+4*i:])))
		if !(*f >= 0 && *f < 1e12) { // also false for NaN
			return b, false
		}
	}
	return b, b.Start > 0 && b.Secs > 0
}

func (b *bucket) add(o *bucket) {
	cpuMax, peak := max(b.CPUMax, o.CPUMax), max(b.PeakW, o.PeakW)
	from := o.fields()
	for i, f := range b.fields() {
		*f += *from[i]
	}
	b.CPUMax, b.PeakW = cpuMax, peak
}

func (b *bucket) record(r Reading, secs float64) {
	one := bucket{Secs: secs, CPU: r.CPU * secs, Mem: r.Mem * secs, CPUMax: r.CPU}
	if r.GPU != nil {
		one.GPU, one.GPUSecs = *r.GPU*secs, secs
	}
	if w := r.total(); r.HasPower && w >= 0 && w < maxWatts {
		one.PowerSecs, one.PeakW = secs, w
		for i := range r.Watts {
			one.Joules[i] = r.Watts[i] * secs
		}
		if r.Power == onBattery {
			one.BattJ = w * secs
		}
	}
	switch r.Power {
	case onBattery:
		one.BattSecs = secs
	case onCharging:
		one.ChargeSecs = secs
	}
	b.add(&one)
}

type Recorder struct {
	meter Meter
	dir   string

	mu      sync.Mutex
	at      time.Time // of the last reading
	last    Reading
	hasLast bool
	cur     bucket   // the minute being filled
	pending []bucket // complete minutes not on disk yet
	hour    int64    // the hour up to which the hours file is complete
	day     int64    // the day the files were last pruned
	today   int64
	todayJ  float64
}

func NewRecorder(m Meter, dir string) (*Recorder, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	return &Recorder{meter: m, dir: dir}, nil
}

func (r *Recorder) minutesFile() string { return filepath.Join(r.dir, "minutes.v1") }
func (r *Recorder) hoursFile() string   { return filepath.Join(r.dir, "hours.v1") }

func (r *Recorder) Run() {
	r.tick(time.Now())
	for now := range time.Tick(sampleEvery) {
		r.tick(now)
	}
}

func (r *Recorder) tick(now time.Time) {
	r.mu.Lock()
	defer r.mu.Unlock()
	// Both times carry the monotonic clock, which stands still while the
	// machine sleeps, so a night asleep adds nothing.
	secs := 0.0
	if !r.at.IsZero() {
		secs = now.Sub(r.at).Seconds()
	}
	if !r.at.IsZero() && secs < 1 {
		return // two ticks after a stall; the next one covers the time
	}
	reading := r.meter.Read(secs)
	r.at = now
	r.hasLast = secs > 0 && secs <= maxGap.Seconds()

	minute := floor(now.Unix(), 60)
	newMinute := minute != r.cur.Start
	if newMinute {
		if r.cur.Secs > 0 {
			r.pending = append(r.pending, r.cur)
		}
		r.cur = bucket{Start: minute}
	}
	if r.hasLast {
		r.last = reading
		r.cur.record(reading, secs)
	}
	if newMinute {
		r.store(now)
	}
}

// store runs once a minute, so a full disk does not fill the journal too.
func (r *Recorder) store(now time.Time) {
	hour := floor(now.Unix(), 3600)
	if len(r.pending) >= flushEvery || hour != r.hour {
		r.flush()
	}
	// An hour is rolled up only once, so all its minutes must be on disk.
	if hour != r.hour && len(r.pending) == 0 {
		if err := r.rollUp(hour); err != nil {
			log.Printf("history: %v", err)
		} else {
			r.hour = hour
		}
	}
	if day := floor(now.Unix(), 86400); day != r.day {
		r.day = day
		for file, keep := range map[string]time.Duration{r.minutesFile(): keepMinutes, r.hoursFile(): keepHours} {
			if err := prune(file, now.Add(-keep).Unix()); err != nil {
				log.Printf("history: %v", err)
			}
		}
	}
}

// Close writes what is still in memory. The unfinished minute goes to disk as
// it is: a restart within the same minute adds a second record for it.
func (r *Recorder) Close() {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.cur.Secs > 0 {
		r.pending = append(r.pending, r.cur)
		r.cur = bucket{Start: r.cur.Start}
	}
	r.flush()
}

func (r *Recorder) flush() {
	if err := appendBuckets(r.minutesFile(), r.pending); err != nil {
		log.Printf("history: %v", err)
		// Keep them for the next try, but not without end.
		r.pending = r.pending[max(0, len(r.pending)-24*60):]
		return
	}
	for i := range r.pending {
		if r.today > 0 && r.pending[i].Start >= r.today {
			r.todayJ += r.pending[i].joules()
		}
	}
	r.pending = r.pending[:0]
}

// rollUp adds every complete hour that is only in the minutes file to the
// hours file. now is the start of the current hour.
func (r *Recorder) rollUp(now int64) error {
	hours, err := readBuckets(r.hoursFile(), 0)
	if err != nil {
		return err
	}
	minutes, err := readBuckets(r.minutesFile(), lastBefore(hours, now)+3600)
	if err != nil {
		return err
	}
	sums := map[int64]*bucket{}
	for i := range minutes {
		h := floor(minutes[i].Start, 3600)
		if h >= now {
			continue
		}
		if sums[h] == nil {
			sums[h] = &bucket{Start: h}
		}
		sums[h].add(&minutes[i])
	}
	var out []bucket
	for _, h := range slices.Sorted(maps.Keys(sums)) {
		out = append(out, *sums[h])
	}
	return appendBuckets(r.hoursFile(), out)
}

// lastBefore is the newest start before now. Records from the future, left by a
// wrong clock, must not hold up the log.
func lastBefore(list []bucket, now int64) int64 {
	last := int64(-3600)
	for i := range list {
		if list[i].Start < now {
			last = max(last, list[i].Start)
		}
	}
	return last
}

// load returns every record from start on, oldest first: hours where fine is
// false and they exist, and minutes for the rest.
func (r *Recorder) load(start, now int64, fine bool) ([]bucket, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	var out []bucket
	from := start
	if !fine {
		hours, err := readBuckets(r.hoursFile(), 0)
		if err != nil {
			return nil, err
		}
		from = max(from, lastBefore(hours, now)+3600)
		for _, h := range hours {
			if h.Start >= start && h.Start < from {
				out = append(out, h)
			}
		}
	}
	minutes, err := readBuckets(r.minutesFile(), from)
	if err != nil {
		return nil, err
	}
	out = append(out, minutes...)
	for _, b := range append(slices.Clone(r.pending), r.cur) {
		if b.Secs > 0 && b.Start >= from {
			out = append(out, b)
		}
	}
	slices.SortStableFunc(out, func(a, b bucket) int { return cmp.Compare(a.Start, b.Start) })
	return out, nil
}

func floor(t, step int64) int64 { return t - t%step }

func readBuckets(path string, from int64) ([]bucket, error) {
	data, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, nil
	} else if err != nil {
		return nil, err
	}
	var out []bucket
	for ; len(data) >= recordSize; data = data[recordSize:] {
		if int64(binary.LittleEndian.Uint32(data)) < from {
			continue
		}
		if b, ok := decodeBucket(data); ok {
			out = append(out, b)
		}
	}
	return out, nil
}

func appendBuckets(path string, list []bucket) error {
	if len(list) == 0 {
		return nil
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return err
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return err
	}
	// A power cut can leave part of a record behind. Write over it.
	var data []byte
	for i := range list {
		data = list[i].encode(data)
	}
	if _, err := f.WriteAt(data, st.Size()-st.Size()%recordSize); err != nil {
		return err
	}
	return f.Close()
}

// prune drops records from before cutoff, once they are a day past it, by
// replacing the file.
func prune(path string, cutoff int64) error {
	list, err := readBuckets(path, 0)
	if err != nil || len(list) == 0 || list[0].Start >= cutoff-86400 {
		return err
	}
	var data []byte
	for i := range list {
		if list[i].Start >= cutoff {
			data = list[i].encode(data)
		}
	}
	tmp := path + ".new"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
