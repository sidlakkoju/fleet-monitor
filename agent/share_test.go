package main

import (
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func (r *pairRig) send(path, token string, body any) *httptest.ResponseRecorder {
	b, _ := json.Marshal(body)
	req := httptest.NewRequest("POST", path, strings.NewReader(string(b)))
	req.Header.Set("Authorization", "Bearer "+token)
	w := httptest.NewRecorder()
	r.srv.ServeHTTP(w, req)
	return w
}

func (r *pairRig) shared() string {
	r.t.Helper()
	w := r.send("/v1/pair-code", testToken, nil)
	var got struct{ Code, Name string }
	if json.Unmarshal(w.Body.Bytes(), &got); w.Code != 200 || got.Code == "" || got.Name != "box" {
		r.t.Fatal(w.Code, w.Body)
	}
	if strings.Contains(w.Body.String(), testToken) {
		r.t.Fatal("the reply holds the token")
	}
	return got.Code
}

func (r *pairRig) offer(link string) int {
	return r.send("/v1/offers", testToken, map[string]string{"link": link}).Code
}

func (r *pairRig) waiting() []string {
	files, _ := filepath.Glob(filepath.Join(r.store.inbox(), "*.json"))
	return files
}

func offerLink(host string) string {
	return "fleety://pair?host=" + host + "&port=9977&code=abc&name=pc"
}

func TestSharedCodesWorkSideBySide(t *testing.T) {
	r := newPairRig(t)
	printed, a, b := r.code(), r.shared(), r.shared()
	r.want(b, 200, "")
	r.want(a, 200, "")
	r.want(a, 410, "used")
	r.want(printed, 200, "")
	late := r.shared()
	r.pass(codeLife)
	r.want(late, 410, "expired")
}

func TestSharedCodesAreCapped(t *testing.T) {
	r := newPairRig(t)
	first := r.shared()
	for range maxSharedCodes {
		r.shared()
	}
	r.want(first, 403, "wrong")
	if len(r.store.shared) != maxSharedCodes {
		t.Fatal(len(r.store.shared))
	}
}

func TestShareNeedsTheToken(t *testing.T) {
	r := newPairRig(t)
	os.Mkdir(r.store.inbox(), 0o700)
	for _, path := range []string{"/v1/pair-code", "/v1/offers"} {
		if w := r.send(path, "wrong", map[string]string{"link": offerLink("a")}); w.Code != 401 {
			t.Errorf("%s: %d", path, w.Code)
		}
	}
	if len(r.store.shared) != 0 || len(r.waiting()) != 0 {
		t.Fatal("something was stored")
	}
}

func TestOfferNeedsAnApp(t *testing.T) {
	r := newPairRig(t)
	if c := r.offer(offerLink("100.64.0.2")); c != 409 {
		t.Fatal(c)
	}
	if exists(r.store.inbox()) {
		t.Fatal("the agent made the inbox itself")
	}
}

func TestOffersWaitForTheApp(t *testing.T) {
	r := newPairRig(t)
	os.Mkdir(r.store.inbox(), 0o700)
	for _, link := range []string{"", "https://pair?host=a&code=b", "fleety://pair?host=a", "fleety://add?host=a&code=b", offerLink(strings.Repeat("a", maxOfferLength))} {
		if c := r.offer(link); c != 400 {
			t.Errorf("%.40q: %d", link, c)
		}
	}
	for range 2 {
		if c := r.offer(offerLink("100.64.0.2")); c != 200 {
			t.Fatal(c)
		}
	}
	files := r.waiting()
	if len(files) != 1 {
		t.Fatal(files)
	}
	var o offer
	b, _ := os.ReadFile(files[0])
	if json.Unmarshal(b, &o) != nil || o.Link != offerLink("100.64.0.2") || o.Expires <= r.store.now().Unix() {
		t.Fatal(string(b))
	}
	if st, _ := os.Stat(files[0]); st.Mode().Perm() != 0o600 {
		t.Fatal(st.Mode())
	}
	for i := range maxOffers - 1 {
		if c := r.offer(offerLink(fmt.Sprintf("100.64.1.%d", i))); c != 200 {
			t.Fatal(c)
		}
	}
	if c := r.offer(offerLink("100.64.2.1")); c != 429 {
		t.Fatal(c)
	}
	r.pass(codeLife)
	if c := r.offer(offerLink("100.64.2.1")); c != 200 || len(r.waiting()) != 1 {
		t.Fatal(c, r.waiting())
	}
}
