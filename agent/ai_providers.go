package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

var errNoLogin = errors.New("no login")

type aiLogin struct {
	token     string
	account   string // identifies the account; only its hash leaves the machine
	workspace string // Codex wants it as a header
	plan      string
	expires   time.Time
}

type aiReading struct {
	plan    string
	windows []AIWindow
	credits *float64
	spend   *AISpend
}

// aiProvider reads one kind of login and asks its provider's usage endpoint,
// the one the provider's own tool asks.
type aiProvider struct {
	id, name string
	login    func() (aiLogin, error)
	request  func(aiLogin) (*http.Request, error)
	parse    func([]byte) (aiReading, error)
}

func aiProviders(home string) []aiProvider {
	dir := func(env, name string) string {
		if d := os.Getenv(env); d != "" {
			return d
		}
		return filepath.Join(home, name)
	}
	claudeDir, codexDir := dir("CLAUDE_CONFIG_DIR", ".claude"), dir("CODEX_HOME", ".codex")
	accountFile := filepath.Join(home, ".claude.json")
	if os.Getenv("CLAUDE_CONFIG_DIR") != "" {
		accountFile = filepath.Join(claudeDir, ".claude.json")
	}
	keychain := &claudeKeychain{read: readClaudeKeychain}
	return []aiProvider{
		{
			id: "claude", name: "Claude",
			login: func() (aiLogin, error) {
				return claudeLogin(filepath.Join(claudeDir, ".credentials.json"), accountFile, keychain)
			},
			request: claudeRequest, parse: parseClaude,
		},
		{
			id: "codex", name: "Codex",
			login:   func() (aiLogin, error) { return codexLogin(filepath.Join(codexDir, "auth.json")) },
			request: codexRequest, parse: parseCodex,
		},
		{
			id: "grok", name: "Grok Build",
			login:   func() (aiLogin, error) { return grokLogin(filepath.Join(home, ".grok", "auth.json")) },
			request: grokRequest, parse: parseGrok,
		},
	}
}

// aiAccountID lets the app recognise the same account on two machines without
// learning which account it is.
func aiAccountID(provider, account string) string {
	if account == "" {
		return ""
	}
	sum := sha256.Sum256([]byte("fleet-agent " + provider + " " + account))
	return provider + "-" + hex.EncodeToString(sum[:6])
}

// nameless stands in for an account that the login does not identify. It is
// still worth showing, but must not be merged with one on another machine.
func nameless() string { return "on " + machineName() }

// readLogin treats a file that is missing or not readable as no login.
func readLogin(path string, into any) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return errNoLogin
	}
	if json.Unmarshal(data, into) != nil {
		return errNoLogin
	}
	return nil
}

// Claude Code keeps its login in a file on Linux and in the Keychain on macOS.

type claudeCredentials struct {
	OAuth struct {
		AccessToken      string  `json:"accessToken"`
		ExpiresAt        float64 `json:"expiresAt"` // milliseconds
		SubscriptionType string  `json:"subscriptionType"`
		RateLimitTier    string  `json:"rateLimitTier"`
		AccountUUID      string  `json:"accountUuid"`
		OrganizationUUID string  `json:"organizationUuid"`
	} `json:"claudeAiOauth"`
}

// claudeKeychain stops asking after a failure other than a missing item. The
// item may be locked or refused to us, and macOS could show a dialog each time.
type claudeKeychain struct {
	read   func() ([]byte, error)
	failed bool
}

func (k *claudeKeychain) credentials(into *claudeCredentials) error {
	if k.failed {
		return &aiError{problem: aiKeychain}
	}
	data, err := k.read()
	if errors.Is(err, errNoLogin) {
		return err
	}
	if err != nil {
		k.failed = true
		return &aiError{problem: aiKeychain}
	}
	if json.Unmarshal(data, into) != nil {
		return errNoLogin
	}
	return nil
}

func claudeLogin(file, accountFile string, keychain *claudeKeychain) (aiLogin, error) {
	var account struct {
		OAuth struct {
			AccountUUID      string `json:"accountUuid"`
			OrganizationUUID string `json:"organizationUuid"`
		} `json:"oauthAccount"`
	}
	_ = readLogin(accountFile, &account)
	identity := func(person, organization string) string {
		if person == "" {
			person, organization = account.OAuth.AccountUUID, account.OAuth.OrganizationUUID
		}
		if person == "" {
			return ""
		}
		return person + " " + organization
	}

	var c claudeCredentials
	if err := readLogin(file, &c); err != nil || c.OAuth.AccessToken == "" {
		c = claudeCredentials{}
		if err := keychain.credentials(&c); err != nil {
			return aiLogin{account: identity("", "")}, err
		}
	}
	o := c.OAuth
	if o.AccessToken == "" {
		return aiLogin{}, errNoLogin
	}
	login := aiLogin{token: o.AccessToken, account: identity(o.AccountUUID, o.OrganizationUUID), plan: claudePlan(o.RateLimitTier, o.SubscriptionType)}
	if login.account == "" {
		login.account = nameless()
	}
	if o.ExpiresAt > 0 {
		login.expires = time.UnixMilli(int64(o.ExpiresAt))
	}
	return login, nil
}

func claudePlan(tier, subscription string) string {
	if _, size, ok := strings.Cut(tier, "claude_max_"); ok && size != "" {
		return "Max " + size
	}
	return title(subscription)
}

func claudeRequest(aiLogin) (*http.Request, error) {
	req, err := http.NewRequest(http.MethodGet, "https://api.anthropic.com/api/oauth/usage", nil)
	if err == nil {
		req.Header.Set("anthropic-beta", "oauth-2025-04-20")
	}
	return req, err
}

func parseClaude(body []byte) (out aiReading, err error) {
	type window struct {
		Utilization *float64 `json:"utilization"`
		ResetsAt    string   `json:"resets_at"`
	}
	var in struct {
		FiveHour *window `json:"five_hour"`
		SevenDay *window `json:"seven_day"`
		Limits   []struct {
			Kind     string   `json:"kind"`
			Percent  *float64 `json:"percent"`
			ResetsAt string   `json:"resets_at"`
			Scope    *struct {
				Model *struct {
					Name string `json:"display_name"`
				} `json:"model"`
			} `json:"scope"`
		} `json:"limits"`
		Extra *struct {
			Enabled  bool    `json:"is_enabled"`
			Limit    float64 `json:"monthly_limit"`
			Used     float64 `json:"used_credits"`
			Currency string  `json:"currency"`
			Decimals *int    `json:"decimal_places"`
		} `json:"extra_usage"`
	}
	if err := json.Unmarshal(body, &in); err != nil {
		return out, err
	}
	add := func(w AIWindow, used *float64, resetsAt string) {
		if used != nil {
			at, _ := time.Parse(time.RFC3339, resetsAt)
			out.add(w, *used, at)
		}
	}
	if in.FiveHour != nil {
		add(AIWindow{ID: "five_hour", Name: "5-hour", Secs: 5 * 3600}, in.FiveHour.Utilization, in.FiveHour.ResetsAt)
	}
	if in.SevenDay != nil {
		add(AIWindow{ID: "seven_day", Name: "Weekly", Secs: 7 * 86400}, in.SevenDay.Utilization, in.SevenDay.ResetsAt)
	}
	for _, l := range in.Limits {
		if l.Kind == "weekly_scoped" && l.Scope != nil && l.Scope.Model != nil && slug(l.Scope.Model.Name) != "" {
			name := l.Scope.Model.Name
			add(AIWindow{ID: "seven_day_" + slug(name), Name: "Weekly " + name, Secs: 7 * 86400, Partial: true}, l.Percent, l.ResetsAt)
		}
	}
	if e := in.Extra; e != nil && e.Enabled {
		decimals := 2
		if e.Decimals != nil {
			decimals = *e.Decimals
		}
		unit := math.Pow10(decimals)
		out.spend = &AISpend{Used: e.Used / unit, Limit: e.Limit / unit, Currency: e.Currency}
	}
	return out, nil
}

// Codex keeps a ChatGPT login in a file. With an API key there is no plan.

func codexLogin(file string) (aiLogin, error) {
	var in struct {
		Tokens *struct {
			AccessToken string `json:"access_token"`
			IDToken     string `json:"id_token"`
			AccountID   string `json:"account_id"`
		} `json:"tokens"`
	}
	if err := readLogin(file, &in); err != nil {
		return aiLogin{}, err
	}
	if in.Tokens == nil || in.Tokens.AccessToken == "" {
		return aiLogin{}, errNoLogin
	}
	t := in.Tokens
	access, id := claims(t.AccessToken), claims(t.IDToken)
	// Members of a workspace share its account ID but have their own limits.
	login := aiLogin{token: t.AccessToken, workspace: t.AccountID, account: t.AccountID + " " + id.Subject}
	if access.Expires > 0 {
		login.expires = time.Unix(int64(access.Expires), 0)
	}
	return login, nil
}

type tokenClaims struct {
	Subject string  `json:"sub"`
	Expires float64 `json:"exp"`
}

// claims reads a JWT without checking it: the provider does that.
func claims(token string) (c tokenClaims) {
	parts := strings.Split(token, ".")
	if len(parts) == 3 {
		if data, err := base64.RawURLEncoding.DecodeString(parts[1]); err == nil {
			_ = json.Unmarshal(data, &c)
		}
	}
	return c
}

func codexRequest(l aiLogin) (*http.Request, error) {
	req, err := http.NewRequest(http.MethodGet, "https://chatgpt.com/backend-api/wham/usage", nil)
	if err == nil && l.workspace != "" {
		req.Header.Set("ChatGPT-Account-Id", l.workspace)
	}
	return req, err
}

func parseCodex(body []byte) (out aiReading, err error) {
	type window struct {
		Used    *float64 `json:"used_percent"`
		Secs    int64    `json:"limit_window_seconds"`
		ResetAt int64    `json:"reset_at"`
	}
	var in struct {
		Plan  string `json:"plan_type"`
		Limit *struct {
			Primary   *window `json:"primary_window"`
			Secondary *window `json:"secondary_window"`
		} `json:"rate_limit"`
		Credits *struct {
			Has       bool `json:"has_credits"`
			Unlimited bool `json:"unlimited"`
			Balance   any  `json:"balance"` // a string so far
		} `json:"credits"`
	}
	if err := json.Unmarshal(body, &in); err != nil {
		return out, err
	}
	out.plan = codexPlan(in.Plan)
	if in.Limit != nil {
		for _, w := range []*window{in.Limit.Primary, in.Limit.Secondary} {
			if w == nil || w.Used == nil {
				continue
			}
			var at time.Time
			if w.ResetAt > 0 {
				at = time.Unix(w.ResetAt, 0)
			}
			// Named by length: which one comes first depends on the plan.
			id, name := windowName(w.Secs)
			out.add(AIWindow{ID: id, Name: name, Secs: w.Secs}, *w.Used, at)
		}
	}
	if c := in.Credits; c != nil && c.Has && !c.Unlimited {
		if left, err := strconv.ParseFloat(fmt.Sprint(c.Balance), 64); err == nil && left >= 0 && !math.IsInf(left, 0) {
			out.credits = ptr(math.Round(left*100) / 100)
		}
	}
	return out, nil
}

func codexPlan(id string) string {
	switch id {
	case "prolite":
		return "Pro 100"
	case "pro":
		return "Pro 200"
	case "promax":
		return "Pro 500"
	case "unknown":
		return ""
	}
	return title(strings.ReplaceAll(id, "_", " "))
}

// Grok Build signs in with a Cursor account and counts against its plan.

func grokLogin(file string) (aiLogin, error) {
	var in map[string]json.RawMessage
	if err := readLogin(file, &in); err != nil {
		return aiLogin{}, err
	}
	var session struct {
		Key     string    `json:"key"`
		UserID  string    `json:"user_id"`
		Expires time.Time `json:"expires_at"`
	}
	if json.Unmarshal(in["cursor::session"], &session) != nil || session.Key == "" {
		return aiLogin{}, errNoLogin
	}
	login := aiLogin{token: session.Key, account: session.UserID, expires: session.Expires}
	if login.account == "" {
		login.account = nameless()
	}
	return login, nil
}

func grokRequest(aiLogin) (*http.Request, error) {
	req, err := http.NewRequest(http.MethodPost, "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage", bytes.NewReader([]byte("{}")))
	if err == nil {
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Connect-Protocol-Version", "1")
	}
	return req, err
}

func parseGrok(body []byte) (out aiReading, err error) {
	var in struct {
		Start json.Number `json:"billingCycleStart"` // milliseconds, sent as strings
		End   json.Number `json:"billingCycleEnd"`
		Plan  *struct {
			Total *float64 `json:"totalPercentUsed"`
			Auto  *float64 `json:"autoPercentUsed"`
			API   *float64 `json:"apiPercentUsed"`
		} `json:"planUsage"`
	}
	if err := json.Unmarshal(body, &in); err != nil {
		return out, err
	}
	if in.Plan == nil {
		return out, nil
	}
	start, _ := in.Start.Int64()
	end, _ := in.End.Int64()
	var at time.Time
	secs := int64(0)
	if end > 0 {
		at = time.UnixMilli(end)
		if start > 0 && end > start {
			secs = (end - start) / 1000
		}
	}
	_, name := windowName(secs)
	if in.Plan.Total != nil {
		out.add(AIWindow{ID: "plan", Name: name, Secs: secs}, *in.Plan.Total, at)
	}
	if in.Plan.API != nil { // otherwise everything counts against one allowance
		if in.Plan.Auto != nil {
			out.add(AIWindow{ID: "plan_own", Name: name + " Cursor models", Secs: secs, Partial: true}, *in.Plan.Auto, at)
		}
		out.add(AIWindow{ID: "plan_other", Name: name + " other models", Secs: secs, Partial: true}, *in.Plan.API, at)
	}
	return out, nil
}

func (r *aiReading) add(w AIWindow, used float64, resetsAt time.Time) {
	if math.IsNaN(used) || used < 0 {
		return
	}
	w.Used = round1(min(used, 100))
	if !resetsAt.IsZero() {
		w.ResetsAt = resetsAt.Unix()
	}
	r.windows = append(r.windows, w)
}

func windowName(secs int64) (id, name string) {
	hours := (secs + 1800) / 3600
	switch {
	case hours <= 0:
		return "plan", "Plan"
	case hours == 5:
		return "five_hour", "5-hour"
	case hours == 7*24:
		return "seven_day", "Weekly"
	case hours >= 28*24 && hours <= 31*24:
		return "month", "Monthly"
	case hours%24 == 0:
		return fmt.Sprintf("%dd", hours/24), fmt.Sprintf("%d-day", hours/24)
	}
	return fmt.Sprintf("%dh", hours), fmt.Sprintf("%d-hour", hours)
}

// slug keeps an ID to characters that are safe in the log.
func slug(name string) string {
	return strings.Trim(strings.Map(func(r rune) rune {
		if r >= 'a' && r <= 'z' || r >= '0' && r <= '9' {
			return r
		}
		return '_'
	}, strings.ToLower(name)), "_")
}

func title(s string) string {
	if s == "" {
		return ""
	}
	return strings.ToUpper(s[:1]) + s[1:]
}
