package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

type pairRig struct {
	t     *testing.T
	store *pairStore
	srv   http.Handler
	skew  atomic.Int64
}

func newPairRig(t *testing.T) *pairRig {
	r := &pairRig{t: t, store: newPairStore(filepath.Join(t.TempDir(), "token"))}
	r.store.now = func() time.Time { return time.Now().Add(time.Duration(r.skew.Load())) }
	r.srv = Handler(NewHub(&fakeCollector{}), testToken, pairHandler(r.store, "box", testToken), shareHandler(r.store, "box"), http.NotFoundHandler(), http.NotFoundHandler(), http.NotFoundHandler())
	return r
}

func (r *pairRig) pass(d time.Duration) { r.skew.Add(int64(d)) }

func (r *pairRig) code() string {
	r.t.Helper()
	s, err := r.store.create()
	if err != nil {
		r.t.Fatal(err)
	}
	return s
}

func (r *pairRig) post(code string) *httptest.ResponseRecorder {
	b, _ := json.Marshal(map[string]string{"code": code})
	req := httptest.NewRequest("POST", "/v1/pair", strings.NewReader(string(b)))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.srv.ServeHTTP(w, req)
	return w
}

func (r *pairRig) want(code string, status int, reason string) {
	r.t.Helper()
	w := r.post(code)
	var got struct{ Error, Token, Name string }
	json.Unmarshal(w.Body.Bytes(), &got)
	if w.Code != status || got.Error != reason {
		r.t.Fatalf("got %d %q, want %d %q", w.Code, got.Error, status, reason)
	}
	if status == 200 && (got.Token != testToken || got.Name != "box") {
		r.t.Fatal("wrong token or name")
	}
	if status != 200 && strings.Contains(w.Body.String(), testToken) {
		r.t.Fatal("a failed try returned the token")
	}
}

func TestPairWorksOnce(t *testing.T) {
	r := newPairRig(t)
	c := r.code()
	r.want(c, 200, "")
	r.want(c, 410, "used")
	r.pass(codeLife)
	r.want(c, 410, "used")
}

func TestPairExpires(t *testing.T) {
	r := newPairRig(t)
	c := r.code()
	r.pass(codeLife - time.Second)
	r.want(c, 200, "")
	c = r.code()
	r.pass(codeLife)
	r.want(c, 410, "expired")
}

func TestPairWrongCode(t *testing.T) {
	r := newPairRig(t)
	r.want("abcdefghijkmnpqr", 403, "wrong") // no code was ever made
	old := r.code()
	c := r.code()
	r.want("", 403, "wrong")
	r.want(old, 403, "wrong") // replaced by the newer one
	r.want(c, 200, "")        // wrong tries do not spend the code
}

func TestPairRateLimit(t *testing.T) {
	r := newPairRig(t)
	c := r.code()
	for range maxFailedPairs {
		r.want("nope", 403, "wrong")
	}
	r.want(c, 429, "slow_down")
	if s := r.post(c).Header().Get("Retry-After"); s == "" || s == "0" {
		t.Fatalf("Retry-After %q", s)
	}
	r.pass(failWindow)
	r.want(c, 200, "")
}

func TestPairOnlyOneWinner(t *testing.T) {
	r := newPairRig(t)
	// Separate handlers share only the file, as two processes would.
	other := pairHandler(r.store, "box", testToken)
	c := r.code()
	var won atomic.Int32
	var wg sync.WaitGroup
	for i := range 8 {
		wg.Go(func() {
			req := httptest.NewRequest("POST", "/v1/pair", strings.NewReader(`{"code":"`+c+`"}`))
			req.Header.Set("Content-Type", "application/json")
			w := httptest.NewRecorder()
			if i%2 == 0 {
				r.srv.ServeHTTP(w, req)
			} else {
				other.ServeHTTP(w, req)
			}
			if w.Code == 200 {
				won.Add(1)
			}
		})
	}
	wg.Wait()
	if won.Load() != 1 {
		t.Fatalf("%d clients got the token", won.Load())
	}
}

func TestPairRequestChecks(t *testing.T) {
	r := newPairRig(t)
	c := r.code()
	for _, tc := range []struct {
		method, kind, body string
		status             int
	}{
		{"GET", "application/json", "", 401},
		{"POST", "text/plain", `{"code":"` + c + `"}`, 415},
		{"POST", "application/json", `{`, 400},
		{"POST", "application/json", `{"code":"` + strings.Repeat("a", 2000) + `"}`, 400},
	} {
		req := httptest.NewRequest(tc.method, "/v1/pair", strings.NewReader(tc.body))
		req.Header.Set("Content-Type", tc.kind)
		w := httptest.NewRecorder()
		r.srv.ServeHTTP(w, req)
		if w.Code != tc.status {
			t.Errorf("%s %s: got %d, want %d", tc.method, tc.kind, w.Code, tc.status)
		}
	}
	r.want(c, 200, "")
}

func TestPairFileHoldsNoSecret(t *testing.T) {
	r := newPairRig(t)
	c := r.code()
	b, err := os.ReadFile(r.store.path())
	if err != nil || strings.Contains(string(b), c) || strings.Contains(string(b), testToken) {
		t.Fatal("the pairing file is unreadable or holds a secret", err)
	}
	if st, _ := os.Stat(r.store.path()); st.Mode().Perm() != 0o600 {
		t.Fatal(st.Mode())
	}
}

func TestSetupCode(t *testing.T) {
	s := setupCode("Alex's Mac & co", netip.MustParseAddr("100.64.0.1"), 9977, "abc")
	u, err := url.Parse(s)
	if err != nil || u.Scheme != "fleety" || u.Host != "pair" || strings.ContainsAny(s, " \n") {
		t.Fatal(s, err)
	}
	q := u.Query()
	if q.Get("host") != "100.64.0.1" || q.Get("port") != "9977" || q.Get("code") != "abc" || q.Get("name") != "Alex's Mac & co" {
		t.Fatal(s)
	}
}
