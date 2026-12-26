package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"time"
)

const (
	maxOffers      = 8
	maxOfferLength = 2048
)

var (
	errNoApp      = errors.New("no_app")
	errOffersFull = errors.New("full")
	errBadOffer   = errors.New("bad_request")
)

type offer struct {
	Link    string `json:"link"`
	Expires int64  `json:"expires"`
}

func (p *pairStore) inbox() string { return filepath.Join(p.dir, "inbox") }

func (p *pairStore) receive(link string) error {
	u, err := url.Parse(link)
	if err != nil || len(link) > maxOfferLength || u.Scheme != "fleety" || u.Host != "pair" {
		return errBadOffer
	}
	q := u.Query()
	if q.Get("host") == "" || q.Get("code") == "" {
		return errBadOffer
	}
	id := sha256.Sum256([]byte(q.Get("host") + ":" + q.Get("port")))
	path := filepath.Join(p.inbox(), hex.EncodeToString(id[:8])+".json")
	return p.locked(func() error {
		if st, err := os.Stat(p.inbox()); errors.Is(err, fs.ErrNotExist) || err == nil && !st.IsDir() {
			return errNoApp
		} else if err != nil {
			return err
		}
		waiting, err := filepath.Glob(filepath.Join(p.inbox(), "*.json"))
		if err != nil {
			return err
		}
		others := 0
		for _, old := range waiting {
			if old == path {
				continue
			}
			var o offer
			b, err := os.ReadFile(old)
			if err != nil || json.Unmarshal(b, &o) != nil || o.Expires <= p.now().Unix() {
				os.Remove(old)
				continue
			}
			others++
		}
		if others >= maxOffers {
			return errOffersFull
		}
		b, err := json.Marshal(offer{Link: link, Expires: p.now().Add(codeLife).Unix()})
		if err != nil {
			return err
		}
		return writeFile(path, b, 0o600)
	})
}

func shareHandler(store *pairStore, name string) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/pair-code", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]any{"v": 1, "name": name, "code": store.share(), "secs": int(codeLife / time.Second)})
	})
	mux.HandleFunc("POST /v1/offers", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Link string `json:"link"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 2*maxOfferLength)).Decode(&body); err != nil {
			fail(w, http.StatusBadRequest, errBadOffer.Error())
			return
		}
		switch err := store.receive(body.Link); {
		case err == nil:
			writeJSON(w, map[string]any{"v": 1})
		case errors.Is(err, errBadOffer):
			fail(w, http.StatusBadRequest, err.Error())
		case errors.Is(err, errNoApp):
			fail(w, http.StatusConflict, err.Error())
		case errors.Is(err, errOffersFull):
			w.Header().Set("Retry-After", strconv.Itoa(int(codeLife/time.Second)))
			fail(w, http.StatusTooManyRequests, err.Error())
		default:
			fail(w, http.StatusInternalServerError, "failed")
		}
	})
	return mux
}
