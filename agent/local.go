package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"strconv"
	"sync"
	"time"
)

const (
	localMaxLine  = 16 << 10
	localMaxReply = 16 << 20
	localTimeout  = 4 * time.Second

	localEnergyEvery = 5 * time.Second
)

type localRequest struct {
	ID     int64  `json:"id"`
	Path   string `json:"path"`
	Cancel bool   `json:"cancel"`
}

type localReply struct {
	ID     int64           `json:"id"`
	Status int             `json:"status"`
	Body   json.RawMessage `json:"body,omitempty"`
}

type localServer struct {
	hub *Hub
	api http.Handler

	outMu sync.Mutex
	out   io.Writer

	mu    sync.Mutex
	stops map[int64]context.CancelFunc
	work  sync.WaitGroup
}

func serveLocal(in io.Reader, out io.Writer, hub *Hub, api http.Handler) error {
	s := &localServer{hub: hub, api: api, out: out, stops: map[int64]context.CancelFunc{}}
	defer s.work.Wait()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	lines := bufio.NewScanner(in)
	lines.Buffer(make([]byte, 0, 1024), localMaxLine)
	for lines.Scan() {
		var req localRequest
		if err := json.Unmarshal(lines.Bytes(), &req); err != nil {
			return err
		}
		s.accept(ctx, req)
	}
	return lines.Err()
}

func (s *localServer) accept(ctx context.Context, req localRequest) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if stop := s.stops[req.ID]; stop != nil {
		stop()
		delete(s.stops, req.ID)
	}
	if req.Cancel {
		return
	}
	target, err := url.Parse(req.Path)
	if err != nil {
		s.write(localReply{ID: req.ID, Status: http.StatusBadRequest})
		return
	}
	ctx, stop := context.WithCancel(ctx)
	s.stops[req.ID] = stop
	s.work.Go(func() {
		defer stop()
		if target.Path == "/v1/stream" {
			s.stream(ctx, req.ID, target.Query())
		} else {
			s.answer(ctx, req.ID, target)
		}
		if ctx.Err() == nil {
			s.mu.Lock()
			delete(s.stops, req.ID)
			s.mu.Unlock()
		}
	})
}

func (s *localServer) stream(ctx context.Context, id int64, query url.Values) {
	ms, _ := strconv.Atoi(query.Get("interval"))
	sub := s.hub.Subscribe(query.Get("detail") == "1", streamInterval(ms))
	defer s.hub.Unsubscribe(sub)
	for {
		select {
		case <-ctx.Done():
			return
		case sample := <-sub.C:
			body, err := json.Marshal(sample)
			if err != nil || ctx.Err() != nil {
				return
			}
			s.write(localReply{ID: id, Status: http.StatusOK, Body: body})
		}
	}
}

func (s *localServer) answer(ctx context.Context, id int64, target *url.URL) {
	w := &localWriter{header: http.Header{}, status: http.StatusOK}
	req := (&http.Request{Method: http.MethodGet, URL: target, Header: http.Header{}, Proto: "HTTP/1.1", ProtoMajor: 1, ProtoMinor: 1}).WithContext(ctx)
	s.api.ServeHTTP(w, req)
	reply := localReply{ID: id, Status: w.status}
	if body := bytes.TrimSpace(w.body.Bytes()); w.status == http.StatusOK && json.Valid(body) {
		reply.Body = body
	}
	if ctx.Err() == nil {
		s.write(reply)
	}
}

func (s *localServer) write(reply localReply) {
	line, err := json.Marshal(reply)
	if err != nil {
		return
	}
	s.outMu.Lock()
	defer s.outMu.Unlock()
	s.out.Write(append(line, '\n'))
}

type localWriter struct {
	header http.Header
	status int
	body   bytes.Buffer
}

func (w *localWriter) Header() http.Header         { return w.header }
func (w *localWriter) WriteHeader(status int)      { w.status = status }
func (w *localWriter) Write(b []byte) (int, error) { return w.body.Write(b) }

type installedAgent struct {
	tokenFile string
	address   func() (netip.AddrPort, error)
	client    *http.Client
}

func newInstalledAgent(tokenFile string, address func() (netip.AddrPort, error)) *installedAgent {
	return &installedAgent{tokenFile: tokenFile, address: address, client: &http.Client{
		Timeout:       localTimeout,
		Transport:     &http.Transport{Proxy: nil, IdleConnTimeout: 10 * time.Second},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
}

func (a *installedAgent) get(ctx context.Context, path, query string) ([]byte, error) {
	token, err := loadToken(a.tokenFile)
	if err != nil {
		return nil, err
	}
	address, err := a.address()
	if err != nil {
		return nil, err
	}
	target := url.URL{Scheme: "http", Host: address.String(), Path: path, RawQuery: query}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target.String(), nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+token)
	res, err := a.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return nil, errors.New(res.Status)
	}
	return io.ReadAll(io.LimitReader(res.Body, localMaxReply))
}

func (a *installedAgent) or(fallback http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if body, err := a.get(r.Context(), r.URL.Path, r.URL.RawQuery); err == nil && json.Valid(body) {
			w.Write(body)
			return
		}
		fallback.ServeHTTP(w, r)
	})
}

func noAIUsage(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, &AIUsage{V: 1, Accounts: []AIAccount{}})
}

func localTokens(home, configDir, dataDir string) http.Handler {
	counter := NewTokenCounter(home, configDir, dataDir)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if counter.enabled() {
			os.MkdirAll(dataDir, 0o700)
		}
		counter.ServeHTTP(w, r)
	})
}

func localAPI(hub *Hub, agent *installedAgent, history *Recorder, tokens http.Handler) http.Handler {
	return api(hub, agent.or(history), agent.or(http.HandlerFunc(noAIUsage)), agent.or(tokens))
}

type localEnergy struct {
	Collector
	agent   *installedAgent
	history *Recorder

	mu     sync.Mutex
	busy   bool
	asked  time.Time
	read   time.Time
	known  *Energy
	knownT time.Time
}

func (c *localEnergy) Collect(detail bool) (*Sample, error) {
	s, err := c.Collector.Collect(detail)
	if err != nil {
		return s, err
	}
	now := time.Now()
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.busy && now.Sub(c.asked) >= localEnergyEvery {
		c.busy, c.asked = true, now
		go c.refresh()
	}
	if c.known != nil && now.Sub(c.knownT) < 3*localEnergyEvery {
		s.Energy = c.known
	}
	return s, nil
}

func (c *localEnergy) refresh() {
	energy := c.fromAgent()
	if energy == nil {
		energy = c.fromMeter(time.Now())
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	c.busy = false
	if energy != nil {
		c.known, c.knownT = energy, time.Now()
	}
}

func (c *localEnergy) fromAgent() *Energy {
	ctx, cancel := context.WithTimeout(context.Background(), localTimeout)
	defer cancel()
	body, err := c.agent.get(ctx, "/v1/snapshot", "")
	var s Sample
	if err != nil || json.Unmarshal(body, &s) != nil {
		return nil
	}
	return s.Energy
}

func (c *localEnergy) fromMeter(now time.Time) *Energy {
	secs := 0.0
	if !c.read.IsZero() {
		secs = now.Sub(c.read).Seconds()
	}
	reading := c.history.meter.Read(secs)
	c.read = now
	if secs <= 0 || secs > maxGap.Seconds() || !reading.HasPower {
		return nil
	}
	y, m, d := now.Date()
	minutes, err := readBuckets(c.history.minutesFile(), time.Date(y, m, d, 0, 0, 0, 0, now.Location()).Unix())
	if err != nil {
		return nil
	}
	joules := 0.0
	for i := range minutes {
		joules += minutes[i].joules()
	}
	return &Energy{Watts: round1(reading.total()), TodayWh: round1(joules / 3600)}
}
