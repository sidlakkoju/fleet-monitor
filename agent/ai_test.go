package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// Replies as the providers send them, with made-up numbers.
const (
	claudeReply = `{"five_hour":{"utilization":42.0,"utilization_precise":41.6,"resets_at":"2030-01-02T15:00:00.123456+00:00"},
	 "seven_day":{"utilization":61.0,"resets_at":"2030-01-05T05:00:00+00:00"},"seven_day_opus":null,
	 "limits":[{"kind":"session","percent":42},{"kind":"weekly_all","percent":61},
	  {"kind":"weekly_scoped","percent":7,"resets_at":"2030-01-05T05:00:00+00:00","scope":{"model":{"id":null,"display_name":"Big Model"},"surface":null}}],
	 "extra_usage":{"is_enabled":true,"monthly_limit":2000,"used_credits":350.0,"currency":"USD","decimal_places":2}}`
	codexReply = `{"email":"someone@example.com","plan_type":"prolite","rate_limit":{"primary_window":{"used_percent":12,"limit_window_seconds":18000,"reset_at":1893596400},
	 "secondary_window":{"used_percent":55,"limit_window_seconds":604800,"reset_at":1893900000}},"credits":{"has_credits":true,"unlimited":false,"balance":"25.5070000000"}}`
	grokReply = `{"billingCycleStart":"1893456000000","billingCycleEnd":"1896134400000","planUsage":{"autoPercentUsed":5.22971,"totalPercentUsed":8.04}}`
)

const (
	claudeToken = "claude-token-example"
	grokToken   = "grok-token-example"
)

func fakeJWT(claims string) string {
	return "e30." + base64.RawURLEncoding.EncodeToString([]byte(claims)) + ".c2ln"
}

func write(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
}

type fakeProviders struct {
	calls  map[string]int
	reply  map[string]func() (int, string, http.Header)
	header map[string]http.Header
}

func (f *fakeProviders) RoundTrip(r *http.Request) (*http.Response, error) {
	f.calls[r.URL.Host]++
	f.header[r.URL.Host] = r.Header.Clone()
	answer := f.reply[r.URL.Host]
	if answer == nil {
		return nil, errors.New("no route to host")
	}
	code, body, header := answer()
	if header == nil {
		header = http.Header{}
	}
	return &http.Response{StatusCode: code, Header: header, Body: io.NopCloser(strings.NewReader(body)), Request: r}, nil
}

func ok(body string) func() (int, string, http.Header) {
	return func() (int, string, http.Header) { return 200, body, nil }
}

const claudeHost, codexHost, grokHost = "api.anthropic.com", "chatgpt.com", "api2.cursor.sh"

func newAI(t *testing.T) (c *AICollector, home string, net *fakeProviders) {
	t.Helper()
	t.Setenv("CLAUDE_CONFIG_DIR", "")
	t.Setenv("CODEX_HOME", "")
	home = t.TempDir()
	write(t, filepath.Join(home, ".claude/.credentials.json"),
		`{"claudeAiOauth":{"accessToken":"`+claudeToken+`","refreshToken":"never-used","expiresAt":2208988800000,"subscriptionType":"max","rateLimitTier":"default_claude_max_5x"}}`)
	write(t, filepath.Join(home, ".claude.json"), `{"oauthAccount":{"accountUuid":"person","organizationUuid":"org"}}`)
	write(t, filepath.Join(home, ".codex/auth.json"),
		`{"tokens":{"access_token":"`+fakeJWT(`{"exp":2208988800}`)+`","id_token":"`+fakeJWT(`{"sub":"person"}`)+`","account_id":"workspace"}}`)
	write(t, filepath.Join(home, ".grok/auth.json"),
		`{"cursor::session":{"key":"`+grokToken+`","user_id":"person","expires_at":"2040-01-01T00:00:00Z"},"https://elsewhere":{"key":"other"}}`)
	net = &fakeProviders{calls: map[string]int{}, header: map[string]http.Header{}, reply: map[string]func() (int, string, http.Header){
		claudeHost: ok(claudeReply), codexHost: ok(codexReply), grokHost: ok(grokReply),
	}}
	c = NewAICollector(home, filepath.Join(home, "config"), home)
	c.client.Transport = net
	return c, home, net
}

func turnOn(t *testing.T, c *AICollector) {
	t.Helper()
	write(t, c.switchFile, "")
}

func (u *AIUsage) window(t *testing.T, provider, id string) AIWindow {
	t.Helper()
	for _, a := range u.Accounts {
		for _, w := range a.Windows {
			if a.Provider == provider && w.ID == id {
				return w
			}
		}
	}
	t.Fatalf("no window %s of %s in %+v", id, provider, u.Accounts)
	return AIWindow{}
}

func TestAIUsageIsOffUntilAsked(t *testing.T) {
	c, _, net := newAI(t)
	now := time.Now()
	c.tick(now)
	if got := c.current(); got.Enabled || len(got.Accounts) != 0 || len(net.calls) != 0 {
		t.Fatalf("not off: %+v, calls %v", got, net.calls)
	}
	turnOn(t, c)
	c.tick(now.Add(time.Minute))
	if got := c.current(); !got.Enabled || len(got.Accounts) != 3 {
		t.Fatalf("not on: %+v", got)
	}
	if err := os.Remove(c.switchFile); err != nil {
		t.Fatal(err)
	}
	c.tick(now.Add(2 * time.Minute))
	if got := c.current(); got.Enabled || len(got.Accounts) != 0 {
		t.Fatalf("still shown after turning it off: %+v", got)
	}
}

func TestAIUsageReadsAllProviders(t *testing.T) {
	c, _, net := newAI(t)
	turnOn(t, c)
	c.tick(time.Now())
	got := c.current()

	if w := got.window(t, "claude", "five_hour"); w.Used != 42 || w.Name != "5-hour" || w.ResetsAt != 1893596400 || w.Secs != 18000 {
		t.Errorf("five_hour = %+v", w)
	}
	if w := got.window(t, "claude", "seven_day_big_model"); w.Used != 7 || w.Name != "Weekly Big Model" || !w.Partial {
		t.Errorf("model window = %+v", w)
	}
	if w := got.window(t, "codex", "seven_day"); w.Used != 55 || w.ResetsAt != 1893900000 {
		t.Errorf("codex week = %+v", w)
	}
	if w := got.window(t, "grok", "plan"); w.Used != 8 || w.Name != "Monthly" || w.ResetsAt != 1896134400 {
		t.Errorf("grok plan = %+v", w)
	}
	claude, codex := got.Accounts[0], got.Accounts[1]
	if claude.Plan != "Max 5x" || codex.Plan != "Pro 100" {
		t.Errorf("plans = %q, %q", claude.Plan, codex.Plan)
	}
	if claude.Spend == nil || *claude.Spend != (AISpend{Used: 3.5, Limit: 20, Currency: "USD"}) {
		t.Errorf("spend = %+v", claude.Spend)
	}
	if codex.Credits == nil || *codex.Credits != 25.51 {
		t.Errorf("credits = %v", codex.Credits)
	}
	if h := net.header[claudeHost]; h.Get("Authorization") != "Bearer "+claudeToken {
		t.Error("Claude did not get its login")
	}
	if h := net.header[grokHost]; h.Get("Authorization") != "Bearer "+grokToken {
		t.Error("Grok did not get its login")
	}
	if h := net.header[codexHost]; h.Get("ChatGPT-Account-Id") != "workspace" {
		t.Error("Codex did not get its workspace")
	}
}

func TestAIUsagePassesNoLoginOn(t *testing.T) {
	c, _, _ := newAI(t)
	turnOn(t, c)
	c.tick(time.Now())
	res := httptest.NewRecorder()
	c.ServeHTTP(res, httptest.NewRequest("GET", "/v1/ai?range=day", nil))
	logged, err := os.ReadFile(c.logFile)
	if err != nil {
		t.Fatal(err)
	}
	for _, secret := range []string{claudeToken, grokToken, "never-used", "e30.", "person", "workspace", "someone@example.com"} {
		if strings.Contains(res.Body.String(), secret) || strings.Contains(string(logged), secret) {
			t.Errorf("%q got out", secret)
		}
	}
}

func TestAIUsagePollsGently(t *testing.T) {
	c, _, net := newAI(t)
	turnOn(t, c)
	start := time.Now()
	limited := 0
	net.reply[codexHost] = func() (int, string, http.Header) {
		limited++
		return 429, "", http.Header{"Retry-After": {"3600"}}
	}
	net.reply[grokHost] = nil // offline
	for m := range 61 {
		c.tick(start.Add(time.Duration(m) * time.Minute))
	}
	if n := net.calls[claudeHost]; n != 13 {
		t.Errorf("%d requests in an hour, want 13", n)
	}
	if limited != 2 {
		t.Errorf("%d requests while rate limited, want 2", limited)
	}
	if n := net.calls[grokHost]; n != 4 { // after 0, 5, 15 and 35 minutes
		t.Errorf("%d requests while offline, want 4", n)
	}
	got := c.current()
	if got.Accounts[1].Problem != aiRateLimited || got.Accounts[2].Problem != aiUnreachable {
		t.Errorf("problems = %q, %q", got.Accounts[1].Problem, got.Accounts[2].Problem)
	}
}

func TestAIUsageKeepsTheLastValues(t *testing.T) {
	c, home, net := newAI(t)
	turnOn(t, c)
	start := time.Now()
	c.tick(start)
	write(t, filepath.Join(home, ".claude/.credentials.json"), `{"claudeAiOauth":{"accessToken":"old","expiresAt":1000}}`)
	calls := net.calls[claudeHost]
	c.tick(start.Add(5 * time.Minute))
	got := c.current()
	if a := got.Accounts[0]; a.Problem != aiLoginExpired || a.ReadAt != start.Unix() || got.window(t, "claude", "five_hour").Used != 42 {
		t.Errorf("after the login expired: %+v", a)
	}
	if net.calls[claudeHost] != calls {
		t.Error("an expired login was sent")
	}
	// Signing out removes the account.
	if err := os.Remove(filepath.Join(home, ".claude/.credentials.json")); err != nil {
		t.Fatal(err)
	}
	c.providers[0].login = func() (aiLogin, error) { return aiLogin{}, errNoLogin } // no Keychain in tests
	c.tick(start.Add(10 * time.Minute))
	if got := c.current(); len(got.Accounts) != 2 {
		t.Errorf("still %d accounts after signing out", len(got.Accounts))
	}
}

func TestAIUsageRefusesRedirectsAndNonsense(t *testing.T) {
	c, _, net := newAI(t)
	turnOn(t, c)
	net.reply[claudeHost] = func() (int, string, http.Header) {
		return 302, "", http.Header{"Location": {"https://elsewhere.example/"}}
	}
	net.reply[codexHost] = ok(`<html>`)
	net.reply[grokHost] = ok(`{}`)
	c.tick(time.Now())
	if net.calls["elsewhere.example"] != 0 {
		t.Fatal("followed a redirect")
	}
	for i, want := range []string{aiRefused, aiUnreadable, aiUnreadable} {
		if a := c.current().Accounts[i]; a.Problem != want || len(a.Windows) != 0 {
			t.Errorf("%s: %+v, want %s", a.Provider, a, want)
		}
	}
}

func TestClaudeKeychain(t *testing.T) {
	dir := t.TempDir()
	reads := 0
	var reply error
	k := &claudeKeychain{read: func() ([]byte, error) {
		reads++
		return []byte(`{"claudeAiOauth":{"accessToken":"a","subscriptionType":"pro","accountUuid":"person","organizationUuid":"org"}}`), reply
	}}
	login := func() (aiLogin, error) { return claudeLogin(filepath.Join(dir, "none"), filepath.Join(dir, "none"), k) }
	if l, err := login(); err != nil || l.token != "a" || l.plan != "Pro" || l.account != "person org" {
		t.Fatalf("login = %+v, %v", l, err)
	}
	reply = errNoLogin
	if _, err := login(); !errors.Is(err, errNoLogin) {
		t.Fatalf("missing item: %v", err)
	}
	reply = errors.New("refused")
	for range 3 {
		var problem *aiError
		if _, err := login(); !errors.As(err, &problem) || problem.problem != aiKeychain {
			t.Fatalf("refused item: %v", err)
		}
	}
	if reads != 3 {
		t.Errorf("asked the Keychain %d times, want 3", reads)
	}
}

func TestAIAccountID(t *testing.T) {
	a, b := aiAccountID("claude", "person org"), aiAccountID("claude", "person org")
	if a != b || !strings.HasPrefix(a, "claude-") || strings.Contains(a, "person") {
		t.Errorf("IDs %q and %q", a, b)
	}
	if a == aiAccountID("codex", "person org") || a == aiAccountID("claude", "person other") {
		t.Error("different accounts share an ID")
	}
}

func TestAIHistory(t *testing.T) {
	c, _, net := newAI(t)
	turnOn(t, c)
	now := time.Now()
	used := 10.0
	net.reply[claudeHost] = func() (int, string, http.Header) {
		used += 10
		b, _ := json.Marshal(map[string]any{"five_hour": map[string]any{"utilization": used}})
		return 200, string(b), nil
	}
	old := now.Add(-40 * 24 * time.Hour).Unix()
	write(t, c.logFile, strings.Join([]string{"garbage", "12 x", ""}, "\n"))
	if err := appendAILog(c.logFile, old, &AIAccount{ID: "claude-old", Windows: []AIWindow{{ID: "five_hour", Used: 1}}}); err != nil {
		t.Fatal(err)
	}
	for _, m := range []int{-60, -55, -30} { // 20, 30 and 40 percent
		c.tick(now.Add(time.Duration(m) * time.Minute))
	}
	if data, _ := os.ReadFile(c.logFile); strings.Contains(string(data), "claude-old") || strings.Contains(string(data), "garbage") {
		t.Error("old lines were kept")
	}
	for _, name := range []string{"day", "week", "month"} {
		res := httptest.NewRecorder()
		c.ServeHTTP(res, httptest.NewRequest("GET", "/v1/ai?tz=UTC&range="+name, nil))
		var got AIUsage
		if err := json.Unmarshal(res.Body.Bytes(), &got); err != nil {
			t.Fatal(err)
		}
		points := got.window(t, "claude", "five_hour").Points
		if len(points) == 0 || got.End <= now.Unix() || (int64(points[0][0])-got.Start)%got.Step != 0 {
			t.Fatalf("%s: %v from %d", name, points, got.Start)
		}
		if last := points[len(points)-1][1]; last != 40 {
			t.Errorf("%s: last point %v, want 40", name, last)
		}
	}
	for query, want := range map[string]int{"": 200, "?range=year": 400, "?range=day&tz=Nowhere": 400} {
		res := httptest.NewRecorder()
		c.ServeHTTP(res, httptest.NewRequest("GET", "/v1/ai"+query, nil))
		if res.Code != want || (query == "" && strings.Contains(res.Body.String(), "points")) {
			t.Errorf("%q: %d %s", query, res.Code, res.Body)
		}
	}
}

func TestSetAIUsage(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "new")
	for _, step := range []struct {
		to   string
		want bool
	}{{"off", false}, {"on", true}, {"on", true}, {"off", false}} {
		if err := setAIUsage(dir, step.to); err != nil {
			t.Fatal(err)
		}
		if _, err := os.Stat(aiSwitchFile(dir)); (err == nil) != step.want {
			t.Errorf("after %s: %v", step.to, err)
		}
	}
	if setAIUsage(dir, "maybe") == nil {
		t.Error("took maybe")
	}
}

func TestWindowNames(t *testing.T) {
	for secs, want := range map[int64]string{0: "Plan", 18000: "5-hour", 17940: "5-hour", 604800: "Weekly", 2592000: "Monthly", 86400: "1-day", 10800: "3-hour"} {
		if _, name := windowName(secs); name != want {
			t.Errorf("%d s = %q, want %q", secs, name, want)
		}
	}
}
