package main

import (
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/klauspost/compress/zstd"
)

type tokenRig struct {
	*TokenCounter
	t    *testing.T
	home string
	now  time.Time
}

func newTokenRig(t *testing.T) *tokenRig {
	for _, env := range []string{"CLAUDE_CONFIG_DIR", "CODEX_HOME", "GROK_HOME"} {
		t.Setenv(env, "")
	}
	home := t.TempDir()
	config, data := filepath.Join(home, "config"), filepath.Join(home, "data")
	os.MkdirAll(config, 0o700)
	os.MkdirAll(data, 0o700)
	os.WriteFile(aiSwitchFile(config), nil, 0o600)
	return &tokenRig{NewTokenCounter(home, config, data), t, home, time.Now()}
}

func (r *tokenRig) write(path string, lines ...string) {
	r.t.Helper()
	path = filepath.Join(r.home, path)
	os.MkdirAll(filepath.Dir(path), 0o700)
	f, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		r.t.Fatal(err)
	}
	defer f.Close()
	fmt.Fprint(f, strings.Join(lines, "\n")+"\n")
}

func (r *tokenRig) at(ago time.Duration) string {
	return r.now.Add(-ago).UTC().Format(time.RFC3339Nano)
}

func (r *tokenRig) expect(provider string, want Tokens) TokenProvider {
	r.t.Helper()
	r.scan(r.now)
	_, bars := edges("week", r.now)
	for _, p := range r.usage(true, bars).Providers {
		if p.ID == provider {
			if p.Total != want {
				r.t.Fatalf("%s: got %+v, want %+v", provider, p.Total, want)
			}
			return p
		}
	}
	if want != (Tokens{}) {
		r.t.Fatalf("%s: missing", provider)
	}
	return TokenProvider{}
}

func (r *tokenRig) claude(id, model string, in, out int, extra string) string {
	return fmt.Sprintf(`{"type":"assistant","timestamp":%q,"requestId":"r%s","message":{"id":"m%s","model":%q,"usage":{"input_tokens":%d,"cache_read_input_tokens":100,"cache_creation_input_tokens":10,"output_tokens":%d%s}}}`, r.at(time.Minute), id, id, model, in, out, extra)
}

func TestClaudeTokensCountRepeatsOnce(t *testing.T) {
	r := newTokenRig(t)
	r.write(".claude/projects/a/1.jsonl", r.claude("1", "opus", 5, 1, ""), r.claude("1", "opus", 5, 40, ""), r.claude("2", "<synthetic>", 9, 9, ""), "not json \"usage\"")
	r.write(".claude/projects/b/2.jsonl", r.claude("1", "opus", 5, 40, ""))
	r.expect("claude", Tokens{5, 100, 10, 40})
	r.write(".claude/projects/a/1.jsonl", r.claude("3", "sonnet", 7, 3, `,"iterations":[{"type":"message","input_tokens":7},{"type":"advisor_message","model":"opus","input_tokens":1000,"output_tokens":20}]`))
	p := r.expect("claude", Tokens{1012, 200, 20, 63})
	if len(p.Models) != 2 || p.Models[0] != (TokenModel{"opus", 1175}) || p.Models[1] != (TokenModel{"sonnet", 120}) {
		t.Fatalf("models %+v", p.Models)
	}
}

func TestTokensWaitForTheWholeLine(t *testing.T) {
	r := newTokenRig(t)
	line := r.claude("1", "opus", 5, 40, "")
	path := filepath.Join(r.home, ".claude/projects/a/1.jsonl")
	os.MkdirAll(filepath.Dir(path), 0o700)
	os.WriteFile(path, []byte(line[:60]), 0o600)
	r.expect("claude", Tokens{})
	os.WriteFile(path, []byte(line+"\n"), 0o600)
	r.expect("claude", Tokens{5, 100, 10, 40})
}

func (r *tokenRig) codex(ago time.Duration, kind, payload string) string {
	return fmt.Sprintf(`{"timestamp":%q,"type":%q,"payload":%s}`, r.at(ago), kind, payload)
}

func count(total, last [3]int) string {
	u := func(v [3]int) string {
		return fmt.Sprintf(`{"input_tokens":%d,"cached_input_tokens":%d,"output_tokens":%d}`, v[0], v[1], v[2])
	}
	return fmt.Sprintf(`{"type":"token_count","info":{"total_token_usage":%s,"last_token_usage":%s}}`, u(total), u(last))
}

func TestCodexTokens(t *testing.T) {
	r := newTokenRig(t)
	path := ".codex/sessions/2026/1.jsonl"
	r.write(path,
		r.codex(9*time.Minute, "session_meta", `{"id":"s1"}`),
		r.codex(8*time.Minute, "turn_context", `{"model":"gpt"}`),
		r.codex(7*time.Minute, "event_msg", count([3]int{100, 60, 5}, [3]int{100, 60, 5})),
		r.codex(6*time.Minute, "event_msg", count([3]int{100, 60, 5}, [3]int{100, 60, 5})),
	)
	r.expect("codex", Tokens{Input: 40, CacheRead: 60, Output: 5})
	r.write(path,
		r.codex(5*time.Minute, "event_msg", count([3]int{300, 160, 15}, [3]int{200, 100, 10})),
		r.codex(4*time.Minute, "token_usage_record", `{"response_id":"x","usage":{"input_tokens":50,"cached_input_tokens":20,"cache_write_input_tokens":10,"output_tokens":1}}`),
		r.codex(4*time.Minute, "event_msg", count([3]int{350, 180, 16}, [3]int{50, 20, 1})),
	)
	r.expect("codex", Tokens{Input: 160, CacheRead: 180, CacheWrite: 10, Output: 16})
}

func TestCodexForkLeavesOutCopiedHistory(t *testing.T) {
	r := newTokenRig(t)
	r.write(".codex/sessions/2.jsonl",
		r.codex(10*time.Minute, "session_meta", `{"id":"s2","forked_from_id":"s1"}`),
		r.codex(10*time.Minute, "turn_context", `{"model":"gpt"}`),
		r.codex(10*time.Minute-20*time.Millisecond, "event_msg", count([3]int{100, 60, 5}, [3]int{100, 60, 5})),
		r.codex(10*time.Minute-40*time.Millisecond, "event_msg", count([3]int{300, 160, 15}, [3]int{200, 100, 10})),
		r.codex(5*time.Minute, "event_msg", count([3]int{310, 160, 17}, [3]int{10, 0, 2})),
	)
	r.expect("codex", Tokens{Input: 10, Output: 2})
}

func TestCodexReadsPackedFiles(t *testing.T) {
	r := newTokenRig(t)
	lines := strings.Join([]string{
		r.codex(9*time.Minute, "session_meta", `{"id":"s1"}`),
		r.codex(8*time.Minute, "turn_context", `{"model":"gpt"}`),
		r.codex(7*time.Minute, "event_msg", count([3]int{100, 60, 5}, [3]int{100, 60, 5})),
	}, "\n") + "\n"
	r.write(".codex/sessions/1.jsonl", strings.TrimSpace(lines))
	r.expect("codex", Tokens{Input: 40, CacheRead: 60, Output: 5})
	enc, _ := zstd.NewWriter(nil)
	os.Remove(filepath.Join(r.home, ".codex/sessions/1.jsonl"))
	os.MkdirAll(filepath.Join(r.home, ".codex/archived_sessions"), 0o700)
	os.WriteFile(filepath.Join(r.home, ".codex/archived_sessions/1.jsonl.zst"), enc.EncodeAll([]byte(lines), nil), 0o600)
	r.expect("codex", Tokens{Input: 40, CacheRead: 60, Output: 5})
	fresh := newTokenRig(t)
	fresh.write(".codex/sessions/x/placeholder.txt", "")
	os.WriteFile(filepath.Join(fresh.home, ".codex/sessions/1.jsonl.zst"), enc.EncodeAll([]byte(lines), nil), 0o600)
	fresh.expect("codex", Tokens{Input: 40, CacheRead: 60, Output: 5})
}

func TestGrokTokens(t *testing.T) {
	r := newTokenRig(t)
	line := fmt.Sprintf(`{"timestamp":%d,"params":{"sessionId":"g","update":{"sessionUpdate":"turn_completed","prompt_id":"p","usage":{"inputTokens":1,"modelUsage":{"grok-4":{"inputTokens":100,"cachedReadTokens":70,"outputTokens":9}}}}}}`, r.now.Add(-time.Minute).Unix())
	r.write(".grok/sessions/a/updates.jsonl", line, line)
	r.write(".grok/sessions/a/other.jsonl", line)
	r.expect("grok", Tokens{Input: 30, CacheRead: 70, Output: 9})
}

func TestTokensSurviveARestart(t *testing.T) {
	r := newTokenRig(t)
	r.write(".claude/projects/a/1.jsonl", r.claude("1", "opus", 5, 40, ""))
	r.expect("claude", Tokens{5, 100, 10, 40})
	os.RemoveAll(filepath.Join(r.home, ".claude"))
	again := *r
	again.TokenCounter = NewTokenCounter(r.home, filepath.Join(r.home, "config"), filepath.Join(r.home, "data"))
	again.expect("claude", Tokens{5, 100, 10, 40})
	again.now = r.now.Add(aiKeep + time.Hour)
	again.expect("claude", Tokens{})
	info, err := os.Stat(r.stateFile)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("state file: %v %v", info, err)
	}
}

func TestTokensAPI(t *testing.T) {
	r := newTokenRig(t)
	get := func(query string) (int, TokenUsage) {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest("GET", "/v1/tokens?"+query, nil))
		var u TokenUsage
		json.Unmarshal(w.Body.Bytes(), &u)
		return w.Code, u
	}
	for _, q := range []string{"range=year", "range=", "range=day&tz=Nowhere"} {
		if code, _ := get(q); code != 400 {
			t.Errorf("%s: %d", q, code)
		}
	}
	if _, u := get("range=day&tz=UTC"); !u.Enabled || !u.Scanning || u.Providers == nil {
		t.Errorf("first answer %+v", u)
	}
	for deadline := time.Now().Add(5 * time.Second); ; time.Sleep(5 * time.Millisecond) {
		if _, u := get("range=day&tz=UTC"); !u.Scanning {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("still scanning")
		}
	}
	os.Remove(r.switchFile)
	if _, u := get("range=day"); u.Enabled || u.Scanning || len(u.Providers) != 0 {
		t.Errorf("switched off %+v", u)
	}
}
