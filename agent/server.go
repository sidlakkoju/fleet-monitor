package main

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/coder/websocket"
)

const (
	maxClients  = 16
	pingEvery   = 5 * time.Second // a phone that vanished is dropped within
	pongTimeout = 4 * time.Second // pingEvery + pongTimeout
)

// Handler serves the read-only API. Every route needs the bearer token except
// pair, which trades a one-time setup code for it.
func Handler(h *Hub, token string, pair, history, ai, tokens http.Handler) http.Handler {
	mux := api(h, history, ai, tokens)
	mux.HandleFunc("GET /v1/stream", h.stream)

	want := sha256.Sum256([]byte("Bearer " + token))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost && r.URL.Path == "/v1/pair" {
			pair.ServeHTTP(w, r)
			return
		}
		got := sha256.Sum256([]byte(r.Header.Get("Authorization")))
		if subtle.ConstantTimeCompare(got[:], want[:]) != 1 {
			w.Header().Set("WWW-Authenticate", "Bearer")
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		mux.ServeHTTP(w, r)
	})
}

func api(h *Hub, history, ai, tokens http.Handler) *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/snapshot", func(w http.ResponseWriter, r *http.Request) {
		s, err := h.Snapshot()
		if err != nil {
			http.Error(w, "collect failed", http.StatusInternalServerError)
			return
		}
		writeJSON(w, s)
	})
	mux.HandleFunc("GET /v1/status", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, h.Status())
	})
	mux.Handle("GET /v1/history", history)
	mux.Handle("GET /v1/ai", ai)
	mux.Handle("GET /v1/tokens", tokens)
	return mux
}

func streamInterval(ms int) time.Duration {
	if ms == 0 {
		ms = 2000
	}
	return time.Duration(min(max(ms, 1000), 10000)) * time.Millisecond
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	json.NewEncoder(w).Encode(v)
}

// stream upgrades to a WebSocket and pushes samples until the client goes away.
// Query: detail=1 adds GPU, sensors and processes; interval=1000..10000 (ms).
func (h *Hub) stream(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	detail := q.Get("detail") == "1"
	ms, _ := strconv.Atoi(q.Get("interval"))
	interval := streamInterval(ms)

	if h.Status().Clients >= maxClients {
		http.Error(w, "too many clients", http.StatusServiceUnavailable)
		return
	}
	c, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		CompressionMode: websocket.CompressionDisabled,
	})
	if err != nil {
		return // Accept already replied
	}
	defer c.CloseNow()

	// The client never sends data. CloseRead still handles pongs and notices a
	// close or a reset at once.
	ctx := c.CloseRead(context.WithoutCancel(r.Context()))
	sub := h.Subscribe(detail, interval)
	defer h.Unsubscribe(sub)

	// The ping catches what TCP does not: a suspended app or a phone that left
	// the network without closing the socket.
	ping := time.NewTicker(pingEvery)
	defer ping.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case s := <-sub.C:
			b, err := json.Marshal(s)
			if err != nil {
				return
			}
			wctx, cancel := context.WithTimeout(ctx, pongTimeout)
			err = c.Write(wctx, websocket.MessageText, b)
			cancel()
			if err != nil {
				return
			}
		case <-ping.C:
			pctx, cancel := context.WithTimeout(ctx, pongTimeout)
			err := c.Ping(pctx)
			cancel()
			if err != nil {
				return
			}
		}
	}
}

func cleanToken(b []byte) string { return strings.TrimSpace(string(b)) }
