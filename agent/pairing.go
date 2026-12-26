package main

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base32"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io/fs"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

// Pairing hands the bearer token to a phone that holds a setup code.
//
// "fleet-agent -pair-code", or -pair with a QR code, writes the hash of a
// one-time secret to a file and prints the secret inside a fleety:// link. The running agent reads that file
// when a client calls POST /v1/pair, so it needs no restart and does nothing
// in between. Only the newest code counts.

const (
	codeLife       = 10 * time.Minute
	maxFailedPairs = 5 // per failWindow, over all clients
	maxSharedCodes = 16
	failWindow     = time.Minute
)

var (
	errCodeWrong   = errors.New("wrong")
	errCodeExpired = errors.New("expired")
	errCodeUsed    = errors.New("used")
)

// pendingCode is the file's content. It never holds the secret itself.
type pendingCode struct {
	Hash    string    `json:"hash"`
	Expires time.Time `json:"expires"`
	Used    bool      `json:"used"`
}

type pairStore struct {
	dir string
	now func() time.Time

	mu     sync.Mutex
	shared []pendingCode
}

func newPairStore(tokenFile string) *pairStore {
	return &pairStore{dir: filepath.Dir(tokenFile), now: time.Now}
}

func (p *pairStore) path() string { return filepath.Join(p.dir, "pairing.json") }

var secretEncoding = base32.NewEncoding("abcdefghijkmnpqrstuvwxyz23456789").WithPadding(base32.NoPadding)

func hashSecret(s string) string {
	h := sha256.Sum256([]byte(s))
	return hex.EncodeToString(h[:])
}

func newSecret() string {
	var b [10]byte // 80 bits, 16 characters
	rand.Read(b[:])
	return secretEncoding.EncodeToString(b[:])
}

func (p *pairStore) share() string {
	secret := newSecret()
	p.mu.Lock()
	defer p.mu.Unlock()
	if len(p.shared) >= maxSharedCodes {
		p.shared = p.shared[1:]
	}
	p.shared = append(p.shared, pendingCode{Hash: hashSecret(secret), Expires: p.now().Add(codeLife)})
	return secret
}

func (p *pairStore) redeemShared(secret string) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	for i := range p.shared {
		if err := p.shared[i].check(secret, p.now()); !errors.Is(err, errCodeWrong) {
			p.shared[i].Used = p.shared[i].Used || err == nil
			return err
		}
	}
	return errCodeWrong
}

func (c pendingCode) check(secret string, now time.Time) error {
	switch {
	case subtle.ConstantTimeCompare([]byte(hashSecret(secret)), []byte(c.Hash)) != 1:
		return errCodeWrong
	case c.Used:
		return errCodeUsed
	case !now.Before(c.Expires):
		return errCodeExpired
	}
	return nil
}

// create replaces any earlier code and returns the new secret.
func (p *pairStore) create() (string, error) {
	secret := newSecret()
	return secret, p.locked(func() error {
		return p.save(pendingCode{Hash: hashSecret(secret), Expires: p.now().Add(codeLife)})
	})
}

// redeem succeeds once per code. It says "expired" or "used" only to a client
// that knows the secret; anyone else just hears "wrong".
func (p *pairStore) redeem(secret string) error {
	if err := p.redeemShared(secret); !errors.Is(err, errCodeWrong) {
		return err
	}
	return p.locked(func() error {
		var c pendingCode
		b, err := os.ReadFile(p.path())
		if errors.Is(err, fs.ErrNotExist) {
			return errCodeWrong
		} else if err != nil {
			return err
		}
		if err := json.Unmarshal(b, &c); err != nil {
			return err
		}
		if err := c.check(secret, p.now()); err != nil {
			return err
		}
		c.Used = true
		return p.save(c) // on disk before the token leaves
	})
}

func (p *pairStore) save(c pendingCode) error {
	b, err := json.Marshal(c)
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(p.dir, ".pairing-*") // mode 600
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(b)
	if err = errors.Join(err, tmp.Close()); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), p.path())
}

// locked keeps the command and the running agent from overwriting each other.
func (p *pairStore) locked(f func() error) error {
	l, err := os.OpenFile(filepath.Join(p.dir, "pairing.lock"), os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return err
	}
	defer l.Close() // also unlocks
	if err := syscall.Flock(int(l.Fd()), syscall.LOCK_EX); err != nil {
		return err
	}
	return f()
}

// failLimiter allows maxFailedPairs failures per failWindow. While it is
// exhausted every attempt is refused, the right code included.
type failLimiter struct {
	mu    sync.Mutex
	fails []time.Time
}

// try runs f unless the limit is reached, and returns how long to wait if so.
func (l *failLimiter) try(now time.Time, f func() error) (wait time.Duration, err error) {
	l.mu.Lock() // held during f, so parallel guesses cannot slip through
	defer l.mu.Unlock()
	for len(l.fails) > 0 && now.Sub(l.fails[0]) >= failWindow {
		l.fails = l.fails[1:]
	}
	if len(l.fails) >= maxFailedPairs {
		return failWindow - now.Sub(l.fails[0]), nil
	}
	if err = f(); err != nil {
		l.fails = append(l.fails, now)
	}
	return 0, err
}

func fail(w http.ResponseWriter, status int, reason string) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(map[string]string{"error": reason})
}

// pairHandler serves POST /v1/pair, the only route that works without the token.
func pairHandler(store *pairStore, name, token string) http.HandlerFunc {
	var limit failLimiter
	return func(w http.ResponseWriter, r *http.Request) {
		// Browsers cannot send this type across sites without a preflight, so a
		// web page cannot use up the failed tries.
		if r.Header.Get("Content-Type") != "application/json" {
			fail(w, http.StatusUnsupportedMediaType, "bad_request")
			return
		}
		var body struct {
			Code string `json:"code"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&body); err != nil {
			fail(w, http.StatusBadRequest, "bad_request")
			return
		}
		wait, err := limit.try(store.now(), func() error { return store.redeem(body.Code) })
		switch {
		case wait > 0:
			w.Header().Set("Retry-After", strconv.Itoa(int(wait/time.Second)+1))
			fail(w, http.StatusTooManyRequests, "slow_down")
		case err == nil:
			writeJSON(w, map[string]any{"v": 1, "name": name, "token": token})
		case errors.Is(err, errCodeWrong):
			fail(w, http.StatusForbidden, err.Error())
		case errors.Is(err, errCodeExpired), errors.Is(err, errCodeUsed):
			fail(w, http.StatusGone, err.Error())
		default:
			fail(w, http.StatusInternalServerError, "failed")
		}
	}
}

// setupCode is what people paste or scan into the app. It holds no token.
func setupCode(name string, ip netip.Addr, port int, secret string) string {
	return "fleety://pair?host=" + ip.String() + "&port=" + strconv.Itoa(port) +
		"&code=" + secret + "&name=" + strings.ReplaceAll(url.QueryEscape(name), "+", "%20")
}
