package main

import (
	"log"
	"runtime/debug"
	"sync"
	"time"
)

const (
	primeDelay  = 250 * time.Millisecond // gap between the two reads behind a first rate
	counterLife = 15 * time.Second       // snapshots this close together share counters
)

// Hub owns the collector. It samples only while someone is subscribed: the
// first subscriber starts the loop goroutine and the last one to leave ends it.
// There is no timer, goroutine or open device handle in between.
type Hub struct {
	col Collector

	colMu    sync.Mutex // guards the four fields below
	lastRead time.Time  // when the collector's counters were last read
	detailed bool       // the last read included the per-process counters
	live     *time.Timer

	mu      sync.Mutex
	subs    map[*Sub]struct{}
	running bool
	wake    chan struct{} // tells the loop that the set of subscribers changed
	latest  *Sample
	samples uint64 // total collections, for /v1/status
}

type Sub struct {
	C        chan *Sample // holds the newest sample only; slow readers skip
	detail   bool
	interval time.Duration
}

func NewHub(c Collector) *Hub {
	return &Hub{col: c, subs: map[*Sub]struct{}{}, wake: make(chan struct{}, 1)}
}

func (h *Hub) Subscribe(detail bool, interval time.Duration) *Sub {
	s := &Sub{C: make(chan *Sample, 1), detail: detail, interval: interval}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.subs[s] = struct{}{}
	if !h.running {
		h.running = true
		go h.loop()
	} else {
		h.poke()
	}
	return s
}

func (h *Hub) Unsubscribe(s *Sub) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.subs, s)
	h.poke()
}

func (h *Hub) poke() {
	select {
	case h.wake <- struct{}{}:
	default:
	}
}

// plan reports what the current subscribers need. ok is false, and the loop is
// marked stopped, once nobody is left.
func (h *Hub) plan() (detail bool, interval time.Duration, ok bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(h.subs) == 0 {
		h.running = false
		h.latest = nil
		return false, 0, false
	}
	for s := range h.subs {
		detail = detail || s.detail
		if interval == 0 || s.interval < interval {
			interval = s.interval
		}
	}
	return detail, interval, true
}

func (h *Hub) loop() {
	log.Print("sampling started")
	defer log.Print("sampling stopped")
	for {
		detail, interval, ok := h.plan()
		if !ok {
			h.release()
			return
		}
		began := time.Now()
		if s, err := h.read(detail); err != nil {
			log.Printf("collect: %v", err)
		} else {
			h.publish(s)
		}
		t := time.NewTimer(max(interval-time.Since(began), interval/4))
	wait:
		for {
			select {
			case <-t.C:
				break wait
			case <-h.wake:
				// A new client should not wait for the next tick, and the
				// last one leaving should stop the loop now.
				t.Stop()
				break wait
			}
		}
	}
}

func (h *Hub) publish(s *Sample) {
	light := s.light()
	h.mu.Lock()
	defer h.mu.Unlock()
	h.latest = light
	for sub := range h.subs {
		out := light
		if sub.detail {
			out = s
		}
		select {
		case <-sub.C:
		default:
		}
		sub.C <- out
	}
}

func (s *Sample) light() *Sample {
	if !s.Detail {
		return s
	}
	c := *s
	c.Detail, c.GPUs, c.Temps, c.Fans, c.Procs = false, nil, nil, nil, nil
	return &c
}

// read collects once, first taking a baseline if the counters are missing or old.
func (h *Hub) read(detail bool) (*Sample, error) {
	h.colMu.Lock()
	defer h.colMu.Unlock()
	if h.live != nil {
		h.live.Stop()
		h.live = nil
	}
	age := time.Since(h.lastRead)
	if age > counterLife || (detail && !h.detailed) {
		if age > counterLife {
			h.col.Release()
		}
		if _, err := h.col.Collect(detail); err != nil {
			return nil, err
		}
		time.Sleep(primeDelay)
	} else if age < primeDelay {
		time.Sleep(primeDelay - age) // too short a window gives noisy rates
	}
	s, err := h.col.Collect(detail)
	h.lastRead, h.detailed = time.Now(), detail
	h.mu.Lock()
	h.samples++
	h.mu.Unlock()
	return s, err
}

func (h *Hub) release() {
	h.colMu.Lock()
	defer h.colMu.Unlock()
	// A client may have come back between plan and here; its loop will prime.
	h.col.Release()
	h.lastRead, h.detailed = time.Time{}, false
	debug.FreeOSMemory()
}

// Snapshot answers the one-shot endpoint. It reuses the stream's latest sample
// when one is running and otherwise reads the counters itself.
func (h *Hub) Snapshot() (*Sample, error) {
	h.mu.Lock()
	latest := h.latest
	h.mu.Unlock()
	if latest != nil {
		return latest, nil
	}
	s, err := h.read(false)
	if err != nil {
		return nil, err
	}
	// One timer drops the counters if no further snapshot follows.
	h.colMu.Lock()
	if h.live == nil {
		h.live = time.AfterFunc(counterLife, h.expire)
	}
	h.colMu.Unlock()
	return s, nil
}

func (h *Hub) expire() {
	h.mu.Lock()
	running := h.running
	h.mu.Unlock()
	if !running {
		h.release()
	}
}

type Status struct {
	Sampling bool   `json:"sampling"`
	Clients  int    `json:"clients"`
	Detail   bool   `json:"detail"`
	Samples  uint64 `json:"samples"`
	Agent    string `json:"agent"`
}

func (h *Hub) Status() Status {
	h.mu.Lock()
	defer h.mu.Unlock()
	st := Status{Sampling: h.running, Clients: len(h.subs), Samples: h.samples, Agent: version}
	for s := range h.subs {
		st.Detail = st.Detail || s.detail
	}
	return st
}
