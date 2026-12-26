package main

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

// AI usage reads how much of the user's AI plans is used up. It is off until
// the user turns it on, because it uses the logins that the providers' own
// command line tools keep on this machine. It never changes or renews a login,
// sends it only to the provider it belongs to, and never passes it on: the API,
// the log file and the error messages hold numbers and names only.
const (
	aiPollEvery = 5 * time.Minute
	aiRateLimit = 15 * time.Minute // pause after a 429 without Retry-After
	aiMaxPause  = time.Hour        // between tries after other failures
	aiKeep      = 35 * 24 * time.Hour
	aiMaxReply  = 1 << 20
)

// Problems the app has a text for.
const (
	aiLoginExpired = "login_expired"
	aiRefused      = "refused"
	aiRateLimited  = "rate_limited"
	aiUnreachable  = "unreachable"
	aiKeychain     = "keychain"
	aiUnreadable   = "unreadable"
)

// AIUsage answers /v1/ai.
type AIUsage struct {
	V        int         `json:"v"`
	Enabled  bool        `json:"enabled"`
	Accounts []AIAccount `json:"accounts"`
	Start    int64       `json:"start,omitempty"` // of the points, unix seconds
	End      int64       `json:"end,omitempty"`
	Step     int64       `json:"step,omitempty"` // seconds covered by one point
}

type AIAccount struct {
	ID       string     `json:"id"`       // the same on every machine with this login
	Provider string     `json:"provider"` // claude, codex or grok
	Name     string     `json:"name"`
	Plan     string     `json:"plan,omitempty"`
	ReadAt   int64      `json:"readAt,omitempty"`  // unix seconds
	Problem  string     `json:"problem,omitempty"` // of the newest try; the values are from ReadAt
	Windows  []AIWindow `json:"windows"`
	Credits  *float64   `json:"credits,omitempty"` // prepaid credits left
	Spend    *AISpend   `json:"spend,omitempty"`
}

// AIWindow is one limit, such as the five hours or the week it counts over.
type AIWindow struct {
	ID       string       `json:"id"`
	Name     string       `json:"name"`
	Partial  bool         `json:"partial,omitempty"` // covers only the models in its name
	Used     float64      `json:"used"`              // percent
	ResetsAt int64        `json:"resetsAt,omitempty"`
	Secs     int64        `json:"secs,omitempty"`   // length of the window
	Points   [][2]float64 `json:"points,omitempty"` // time and highest percent in each step
}

// AISpend is what was paid on top of the plan this month.
type AISpend struct {
	Used     float64 `json:"used"`
	Limit    float64 `json:"limit,omitempty"`
	Currency string  `json:"currency,omitempty"`
}

type aiState struct {
	account AIAccount
	next    time.Time // of the next try, without a monotonic clock, so sleep counts
	fails   int
	known   bool // a login was found
}

type AICollector struct {
	switchFile string // exists while the collector is on
	logFile    string
	client     *http.Client
	providers  []aiProvider

	mu     sync.Mutex
	on     bool
	states []aiState // one for each provider
	pruned int64     // the day the log was last pruned
}

func NewAICollector(home, configDir, dataDir string) *AICollector {
	providers := aiProviders(home)
	return &AICollector{
		switchFile: aiSwitchFile(configDir),
		logFile:    filepath.Join(dataDir, "ai.v1"),
		client: &http.Client{
			Timeout: 20 * time.Second,
			// A redirect could carry the login to another host.
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
		providers: providers,
		states:    make([]aiState, len(providers)),
	}
}

func aiSwitchFile(configDir string) string { return filepath.Join(configDir, "ai-usage") }

func switchAIUsage(configDir string, on bool) error {
	file := aiSwitchFile(configDir)
	if on {
		if err := os.MkdirAll(configDir, 0o700); err != nil {
			return err
		}
		return os.WriteFile(file, nil, 0o600)
	}
	if err := os.Remove(file); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	return nil
}

// setAIUsage turns the collector on or off. A running agent notices within a minute.
func setAIUsage(configDir, to string) error {
	if to != "on" && to != "off" {
		return errors.New("use -ai-usage on or -ai-usage off")
	}
	if err := switchAIUsage(configDir, to == "on"); err != nil {
		return err
	}
	if to == "on" {
		fmt.Println("AI usage is on. Within a minute the agent starts to read your plan limits with the logins of\nClaude Code, Codex and Grok Build on this machine, if there are any. Turn it off with -ai-usage off.")
	} else {
		fmt.Println("AI usage is off.")
	}
	return nil
}

func (c *AICollector) Run() {
	c.tick(time.Now())
	for now := range time.Tick(time.Minute) {
		c.tick(now)
	}
}

func (c *AICollector) tick(now time.Time) {
	now = now.Round(0)
	_, err := os.Stat(c.switchFile)
	c.mu.Lock()
	c.on = err == nil
	if !c.on {
		clear(c.states)
	}
	c.mu.Unlock()
	if err != nil {
		return
	}
	for i, p := range c.providers {
		c.mu.Lock()
		// A clock that was set back must not stop the readings.
		wait := c.states[i].next.Sub(now)
		c.mu.Unlock()
		if wait <= 0 || wait > 48*time.Hour {
			c.read(i, p, now)
		}
	}
	if day := floor(now.Unix(), 86400); day != c.pruned {
		c.pruned = day
		if err := pruneAILog(c.logFile, now.Add(-aiKeep).Unix()); err != nil {
			log.Printf("ai usage: %v", err)
		}
	}
}

// read asks one provider. Only the collector's goroutine calls it, so no lock
// is held during the request.
func (c *AICollector) read(i int, p aiProvider, now time.Time) {
	login, err := p.login()
	var got aiReading
	if err == nil && !login.expires.IsZero() && !login.expires.After(now) {
		err = &aiError{problem: aiLoginExpired}
	}
	if err == nil {
		got, err = c.ask(p, login)
	}

	c.mu.Lock()
	defer c.mu.Unlock()
	st := &c.states[i]
	st.next = now.Add(aiPollEvery)
	if errors.Is(err, errNoLogin) {
		*st = aiState{next: st.next}
		return
	}
	id := aiAccountID(p.id, login.account)
	if login.account != "" && st.account.ID != id { // the first reading, or another account signed in
		*st = aiState{next: st.next, account: AIAccount{ID: id, Windows: []AIWindow{}}}
	}
	a := &st.account
	a.Provider, a.Name = p.id, p.name
	st.known = a.ID != ""
	if err != nil {
		var problem *aiError
		if !errors.As(err, &problem) {
			problem = &aiError{problem: aiUnreachable}
		}
		if a.Problem != problem.problem {
			log.Printf("ai usage: %s: %v", p.id, problem)
		}
		a.Problem = problem.problem
		if problem.problem != aiLoginExpired { // that one costs no request
			st.next = now.Add(max(problem.wait, min(aiPollEvery<<min(st.fails, 4), aiMaxPause)))
			st.fails++
		}
		return
	}
	st.fails = 0
	a.Problem = ""
	a.ReadAt = now.Unix()
	a.Plan = got.plan
	if a.Plan == "" {
		a.Plan = login.plan
	}
	a.Windows, a.Credits, a.Spend = got.windows, got.credits, got.spend
	if err := appendAILog(c.logFile, now.Unix(), a); err != nil {
		log.Printf("ai usage: %v", err)
	}
}

// aiError never holds a reply, a header or a login.
type aiError struct {
	problem string
	status  int
	wait    time.Duration
}

func (e *aiError) Error() string {
	if e.status != 0 {
		return fmt.Sprintf("%s (HTTP %d)", e.problem, e.status)
	}
	return e.problem
}

func (c *AICollector) ask(p aiProvider, login aiLogin) (aiReading, error) {
	req, err := p.request(login)
	if err != nil {
		return aiReading{}, &aiError{problem: aiUnreadable}
	}
	req.Header.Set("Authorization", "Bearer "+login.token)
	req.Header.Set("Accept", "application/json")
	req.Header.Set("User-Agent", "fleet-agent/"+version)
	res, err := c.client.Do(req)
	if err != nil {
		return aiReading{}, &aiError{problem: aiUnreachable}
	}
	defer res.Body.Close()
	switch {
	case res.StatusCode == http.StatusUnauthorized:
		return aiReading{}, &aiError{problem: aiLoginExpired, status: res.StatusCode}
	case res.StatusCode == http.StatusTooManyRequests:
		return aiReading{}, &aiError{problem: aiRateLimited, status: res.StatusCode, wait: retryAfter(res.Header.Get("Retry-After"))}
	case res.StatusCode >= 500:
		return aiReading{}, &aiError{problem: aiUnreachable, status: res.StatusCode}
	case res.StatusCode != http.StatusOK:
		return aiReading{}, &aiError{problem: aiRefused, status: res.StatusCode}
	}
	body, err := io.ReadAll(io.LimitReader(res.Body, aiMaxReply))
	if err != nil {
		return aiReading{}, &aiError{problem: aiUnreachable}
	}
	got, err := p.parse(body)
	if err != nil || len(got.windows) == 0 {
		return aiReading{}, &aiError{problem: aiUnreadable}
	}
	return got, nil
}

func retryAfter(value string) time.Duration {
	if secs, err := strconv.Atoi(value); err == nil && secs >= 0 {
		return min(time.Duration(secs)*time.Second, 24*time.Hour)
	}
	if at, err := http.ParseTime(value); err == nil {
		return min(max(time.Until(at), 0), 24*time.Hour)
	}
	return aiRateLimit
}

// ServeHTTP answers with the newest reading, and with the logged ones if a
// range is given. It never causes a request to a provider.
func (c *AICollector) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	out := c.current()
	if name := r.URL.Query().Get("range"); name != "" {
		loc, err := zone(r)
		if err != nil {
			http.Error(w, "unknown time zone", http.StatusBadRequest)
			return
		}
		step := map[string]int64{"day": 600, "week": 3600, "month": 6 * 3600}[name]
		if step == 0 {
			http.Error(w, "range must be day, week or month", http.StatusBadRequest)
			return
		}
		_, bars := edges(name, time.Now().In(loc))
		out.Start, out.End, out.Step = bars[0], bars[len(bars)-1], step
		if err := out.addPoints(c.logFile); err != nil {
			http.Error(w, "history unreadable", http.StatusInternalServerError)
			return
		}
	}
	writeJSON(w, out)
}

func (c *AICollector) current() *AIUsage {
	c.mu.Lock()
	defer c.mu.Unlock()
	out := &AIUsage{V: 1, Enabled: c.on, Accounts: []AIAccount{}}
	for i := range c.states {
		if c.states[i].known {
			a := c.states[i].account
			a.Windows = slices.Clone(a.Windows) // addPoints writes to it
			out.Accounts = append(out.Accounts, a)
		}
	}
	return out
}

// The log has one line for each reading of an account:
//
//	1798232000 claude-0123456789ab five_hour=18 seven_day=33
func appendAILog(path string, at int64, a *AIAccount) error {
	line := fmt.Appendf(nil, "%d %s", at, a.ID)
	for _, w := range a.Windows {
		line = fmt.Appendf(line, " %s=%g", w.ID, w.Used)
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return err
	}
	defer f.Close()
	if _, err := f.Write(append(line, '\n')); err != nil {
		return err
	}
	return f.Close()
}

func readAILog(path string) ([]byte, error) {
	data, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, nil
	}
	return data, err
}

func (u *AIUsage) addPoints(path string) error {
	data, err := readAILog(path)
	if err != nil {
		return err
	}
	type key struct{ account, window string }
	highest := map[key]map[int64]float64{}
	for line := range strings.Lines(string(data)) {
		fields := strings.Fields(line)
		if len(fields) < 3 {
			continue
		}
		at, err := strconv.ParseInt(fields[0], 10, 64)
		if err != nil || at < u.Start || at >= u.End {
			continue
		}
		slot := u.Start + floor(at-u.Start, u.Step)
		for _, field := range fields[2:] {
			id, value, _ := strings.Cut(field, "=")
			used, err := strconv.ParseFloat(value, 64)
			if err != nil || !(used >= 0 && used < 1e6) {
				continue
			}
			k := key{fields[1], id}
			if highest[k] == nil {
				highest[k] = map[int64]float64{}
			}
			highest[k][slot] = max(highest[k][slot], used)
		}
	}
	for i := range u.Accounts {
		a := &u.Accounts[i]
		for j := range a.Windows {
			slots := highest[key{a.ID, a.Windows[j].ID}]
			for t := u.Start; t < u.End; t += u.Step {
				if used, ok := slots[t]; ok {
					a.Windows[j].Points = append(a.Windows[j].Points, [2]float64{float64(t), used})
				}
			}
		}
	}
	return nil
}

func pruneAILog(path string, cutoff int64) error {
	data, err := readAILog(path)
	if err != nil || len(data) == 0 {
		return err
	}
	var kept bytes.Buffer
	for line := range bytes.Lines(data) {
		first, _, _ := bytes.Cut(line, []byte(" "))
		if at, err := strconv.ParseInt(string(first), 10, 64); err == nil && at >= cutoff && line[len(line)-1] == '\n' {
			kept.Write(line)
		}
	}
	if kept.Len() == len(data) {
		return nil
	}
	tmp := path + ".new"
	if err := os.WriteFile(tmp, kept.Bytes(), 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
