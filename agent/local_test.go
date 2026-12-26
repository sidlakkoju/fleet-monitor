package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type localRig struct {
	t     *testing.T
	in    *io.PipeWriter
	lines *bufio.Scanner
	done  chan error
}

func newLocalRig(t *testing.T, hub *Hub, api http.Handler) *localRig {
	inRead, inWrite := io.Pipe()
	outRead, outWrite := io.Pipe()
	r := &localRig{t: t, in: inWrite, lines: bufio.NewScanner(outRead), done: make(chan error, 1)}
	go func() { r.done <- serveLocal(inRead, outWrite, hub, api); outWrite.Close() }()
	return r
}

func (r *localRig) send(line string) { fmt.Fprintln(r.in, line) }

func (r *localRig) next() localReply {
	r.t.Helper()
	if !r.lines.Scan() {
		r.t.Fatalf("no reply: %v", r.lines.Err())
	}
	var reply localReply
	if err := json.Unmarshal(r.lines.Bytes(), &reply); err != nil {
		r.t.Fatal(err)
	}
	return reply
}

func noAgent(t *testing.T) *installedAgent {
	return newInstalledAgent(filepath.Join(t.TempDir(), "token"), func() (netip.AddrPort, error) { return netip.AddrPort{}, errors.New("none") })
}

func TestLocalAnswersAndStreams(t *testing.T) {
	col := &fakeCollector{}
	hub := NewHub(col)
	dir := filepath.Join(t.TempDir(), "absent")
	r := newLocalRig(t, hub, localAPI(hub, noAgent(t), &Recorder{meter: NewMeter(), dir: dir}, localTokens(dir, dir, dir)))

	r.send(`{"id":1,"path":"/v1/snapshot"}`)
	if got := r.next(); got.ID != 1 || got.Status != 200 || !strings.Contains(string(got.Body), `"detail":false`) {
		t.Fatalf("snapshot: %+v", got)
	}
	r.send(`{"id":2,"path":"/v1/nothing"}`)
	if got := r.next(); got.ID != 2 || got.Status != 404 || got.Body != nil {
		t.Fatalf("unknown path: %+v", got)
	}
	r.send(`{"id":3,"path":"/v1/history?range=day"}`)
	var history History
	if got := r.next(); json.Unmarshal(got.Body, &history) != nil || history.Range != "day" || history.Since != 0 {
		t.Fatalf("history: %+v", got)
	}
	if _, err := os.Stat(dir); err == nil {
		t.Error("reading the history created its folder")
	}
	r.send(`{"id":4,"path":"/v1/ai"}`)
	if got := r.next(); !strings.Contains(string(got.Body), `"enabled":false`) {
		t.Fatalf("ai: %+v", got)
	}

	r.send(`{"id":4,"path":"/v1/tokens?range=day"}`)
	if got := r.next(); !strings.Contains(string(got.Body), `"enabled":false`) {
		t.Fatalf("tokens: %+v", got)
	}

	r.send(`{"id":5,"path":"/v1/stream?detail=1&interval=1000"}`)
	for range 2 {
		if got := r.next(); got.ID != 5 || !strings.Contains(string(got.Body), `"procs"`) {
			t.Fatalf("stream: %+v", got)
		}
	}
	r.send(`{"id":5,"cancel":true}`)
	eventually(t, 2*time.Second, "sampling stops", func() bool { return !hub.Status().Sampling })

	r.send(`{"id":6,"path":"/v1/stream?detail=1"}`)
	r.next()
	r.in.Close()
	select {
	case err := <-r.done:
		if err != nil {
			t.Error(err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("still running after stdin closed")
	}
	eventually(t, 2*time.Second, "sampling stops with stdin", func() bool { return !hub.Status().Sampling })
}

func TestLocalAsksTheInstalledAgent(t *testing.T) {
	var seen *http.Request
	status := http.StatusOK
	agent := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seen = r
		w.WriteHeader(status)
		fmt.Fprint(w, `{"v":1,"from":"agent"}`)
	}))
	defer agent.Close()
	tokenFile := filepath.Join(t.TempDir(), "token")
	if err := os.WriteFile(tokenFile, []byte(testToken), 0o600); err != nil {
		t.Fatal(err)
	}
	installed := newInstalledAgent(tokenFile, func() (netip.AddrPort, error) {
		return netip.ParseAddrPort(strings.TrimPrefix(agent.URL, "http://"))
	})
	h := localAPI(NewHub(&fakeCollector{}), installed, &Recorder{meter: NewMeter(), dir: t.TempDir()}, http.NotFoundHandler())
	get := func(path string) string {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		return w.Body.String()
	}
	if got := get("/v1/history?range=week&tz=UTC"); !strings.Contains(got, "agent") {
		t.Errorf("history did not come from the agent: %s", got)
	}
	if seen.URL.RequestURI() != "/v1/history?range=week&tz=UTC" || seen.Header.Get("Authorization") != "Bearer "+testToken {
		t.Errorf("asked %s", seen.URL)
	}
	if got := get("/v1/ai"); !strings.Contains(got, "agent") {
		t.Errorf("AI usage did not come from the agent: %s", got)
	}
	status = http.StatusNotFound
	if got := get("/v1/history?range=week"); !strings.Contains(got, `"range":"week"`) {
		t.Errorf("no fallback to the log on disk: %s", got)
	}
	if got := get("/v1/snapshot"); strings.Contains(got, "agent\"") && strings.Contains(got, "from") {
		t.Errorf("the snapshot must be read here: %s", got)
	}
}

type steadyMeter struct{}

func (steadyMeter) Read(float64) Reading {
	return Reading{HasPower: true, Watts: [numParts]float64{40, 60}}
}
func (steadyMeter) Parts() []Part { return nil }

func TestLocalEnergy(t *testing.T) {
	body := `{"v":1,"energy":{"watts":84.2,"todayWh":1240.5}}`
	agent := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, body) }))
	defer agent.Close()
	tokenFile := filepath.Join(t.TempDir(), "token")
	if err := os.WriteFile(tokenFile, []byte(testToken), 0o600); err != nil {
		t.Fatal(err)
	}
	installed := newInstalledAgent(tokenFile, func() (netip.AddrPort, error) {
		return netip.ParseAddrPort(strings.TrimPrefix(agent.URL, "http://"))
	})
	history := &Recorder{meter: steadyMeter{}, dir: t.TempDir()}
	now := time.Now()
	if err := appendBuckets(history.minutesFile(), []bucket{{Start: now.Unix(), Secs: 60, Joules: [numParts]float64{3600, 7200}}}); err != nil {
		t.Fatal(err)
	}
	before, _ := os.ReadFile(history.minutesFile())

	c := &localEnergy{Collector: &fakeCollector{}, agent: installed, history: history}
	if s, _ := c.Collect(false); s.Energy != nil {
		t.Errorf("energy before the first answer: %+v", s.Energy)
	}
	eventually(t, 2*time.Second, "the agent's energy", func() bool {
		s, _ := c.Collect(false)
		return s.Energy != nil && s.Energy.Watts == 84.2 && s.Energy.TodayWh == 1240.5
	})

	body = `{"v":1}`
	if e := c.fromAgent(); e != nil {
		t.Errorf("an old agent gave energy: %+v", e)
	}
	if e := c.fromMeter(now); e != nil {
		t.Errorf("the first reading covers no time, got %+v", e)
	}
	if e := c.fromMeter(now.Add(5 * time.Second)); e == nil || e.Watts != 100 || e.TodayWh != 3 {
		t.Errorf("own reading: %+v", e)
	}
	if after, _ := os.ReadFile(history.minutesFile()); string(before) != string(after) {
		t.Error("reading changed the log")
	}
}
