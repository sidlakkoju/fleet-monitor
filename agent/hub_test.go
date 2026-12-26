package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"
)

type fakeCollector struct{ light, detail, released atomic.Int32 }

func (f *fakeCollector) Collect(detail bool) (*Sample, error) {
	s := &Sample{V: 1, Detail: detail}
	if detail {
		f.detail.Add(1)
		s.Procs = &ProcList{Total: 1}
	} else {
		f.light.Add(1)
	}
	return s, nil
}
func (f *fakeCollector) Release() { f.released.Add(1) }

const testToken = "0123456789012345678901234567890123456789"

func dial(t *testing.T, url, query string) *websocket.Conn {
	t.Helper()
	c, _, err := websocket.Dial(context.Background(), url+"/v1/stream?"+query, &websocket.DialOptions{
		HTTPHeader: http.Header{"Authorization": {"Bearer " + testToken}},
	})
	if err != nil {
		t.Fatal(err)
	}
	return c
}

func readMsg(t *testing.T, c *websocket.Conn) string {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	_, b, err := c.Read(ctx)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func eventually(t *testing.T, within time.Duration, what string, ok func() bool) {
	t.Helper()
	for end := time.Now().Add(within); time.Now().Before(end); time.Sleep(20 * time.Millisecond) {
		if ok() {
			return
		}
	}
	t.Fatalf("timed out: %s", what)
}

func TestSamplesOnlyWhileSubscribed(t *testing.T) {
	t.Parallel()
	f := &fakeCollector{}
	h := NewHub(f)
	srv := httptest.NewServer(Handler(h, testToken, http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler()))
	defer srv.Close()

	time.Sleep(100 * time.Millisecond)
	if f.light.Load()+f.detail.Load() != 0 {
		t.Fatal("collected with no client")
	}

	c := dial(t, srv.URL, "interval=1000")
	if m := readMsg(t, c); strings.Contains(m, `"procs"`) || f.detail.Load() != 0 {
		t.Fatal("a light client triggered detail work")
	}
	d := dial(t, srv.URL, "detail=1&interval=1000")
	if m := readMsg(t, d); !strings.Contains(m, `"procs"`) {
		t.Fatalf("no detail in %s", m)
	}
	if m := readMsg(t, c); strings.Contains(m, `"procs"`) {
		t.Fatal("detail leaked to the light client")
	}
	d.Close(websocket.StatusNormalClosure, "")
	eventually(t, time.Second, "detail off", func() bool { return !h.Status().Detail })
	readMsg(t, c)
	n := f.detail.Load()
	readMsg(t, c)
	if f.detail.Load() != n {
		t.Fatal("detail work went on after the detail client left")
	}

	c.CloseNow() // as abrupt as it gets on a live network
	eventually(t, time.Second, "sampling off", func() bool { return !h.Status().Sampling })
	eventually(t, time.Second, "release", func() bool { return f.released.Load() > 0 })
	n = f.light.Load()
	time.Sleep(1500 * time.Millisecond)
	if f.light.Load() != n {
		t.Fatal("still sampling after the last client left")
	}
}

// A suspended app keeps its socket open but stops answering pings.
func TestSilentClientIsDropped(t *testing.T) {
	t.Parallel()
	h := NewHub(&fakeCollector{})
	srv := httptest.NewServer(Handler(h, testToken, http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler()))
	defer srv.Close()
	c := dial(t, srv.URL, "interval=1000")
	defer c.CloseNow()
	readMsg(t, c) // never read again, so no pongs go out
	eventually(t, pingEvery+pongTimeout+time.Second, "drop", func() bool { return !h.Status().Sampling })
}

func TestAuth(t *testing.T) {
	f := &fakeCollector{}
	h := Handler(NewHub(f), testToken, http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler())
	for _, auth := range []string{"", testToken, "Bearer ", "Bearer wrong", "Bearer " + testToken + "x"} {
		for _, path := range []string{"/v1/snapshot", "/v1/stream", "/v1/status", "/"} {
			r := httptest.NewRequest("GET", path, nil)
			r.Header.Set("Authorization", auth)
			w := httptest.NewRecorder()
			h.ServeHTTP(w, r)
			if w.Code != http.StatusUnauthorized {
				t.Errorf("%q on %s: got %d", auth, path, w.Code)
			}
		}
	}
	if f.light.Load() != 0 {
		t.Error("an unauthorised request triggered a collection")
	}
	r := httptest.NewRequest("GET", "/v1/snapshot", nil)
	r.Header.Set("Authorization", "Bearer "+testToken)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"v":1`) {
		t.Errorf("snapshot: %d %s", w.Code, w.Body)
	}
}
