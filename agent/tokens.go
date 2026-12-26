package main

import (
	"bufio"
	"bytes"
	"cmp"
	"encoding/gob"
	"encoding/json"
	"errors"
	"hash/fnv"
	"io"
	"io/fs"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/klauspost/compress/zstd"
)

const (
	tokenScanEvery = time.Hour
	tokenScanPause = time.Minute
	tokenMaxLine   = 64 << 20
	tokenTopModels = 5
)

type TokenUsage struct {
	V         int             `json:"v"`
	Enabled   bool            `json:"enabled"`
	Scanning  bool            `json:"scanning"`
	Start     int64           `json:"start"`
	End       int64           `json:"end"`
	Providers []TokenProvider `json:"providers"`
}

type TokenProvider struct {
	ID     string       `json:"id"`
	Name   string       `json:"name"`
	Total  Tokens       `json:"total"`
	Models []TokenModel `json:"models"`
	Bars   []TokenBar   `json:"bars"`
}

type Tokens struct {
	Input      uint64 `json:"input"`
	CacheRead  uint64 `json:"cacheRead"`
	CacheWrite uint64 `json:"cacheWrite"`
	Output     uint64 `json:"output"`
}

func (t Tokens) sum() uint64 { return t.Input + t.CacheRead + t.CacheWrite + t.Output }

func (t *Tokens) add(o Tokens) {
	t.Input += o.Input
	t.CacheRead += o.CacheRead
	t.CacheWrite += o.CacheWrite
	t.Output += o.Output
}

func (t *Tokens) raise(o Tokens) {
	t.Input = max(t.Input, o.Input)
	t.CacheRead = max(t.CacheRead, o.CacheRead)
	t.CacheWrite = max(t.CacheWrite, o.CacheWrite)
	t.Output = max(t.Output, o.Output)
}

type TokenModel struct {
	Name   string `json:"name"`
	Tokens uint64 `json:"tokens"`
}

type TokenBar struct {
	T   int64 `json:"t"`
	End int64 `json:"end"`
	Tokens
}

type tokenRecord struct {
	At    int64
	Model uint16
	Tokens
}

type tokenFile struct {
	Offset int64
	Size   int64
	MTime  int64
	Codex  codexState
}

type tokenState struct {
	Files   map[uint64]tokenFile
	Models  []string
	Records map[uint64]tokenRecord
}

type tokenSource struct {
	provider string
	dirs     []string
	file     string
	markers  [][]byte
	parse    func(line []byte, st *codexState, emit tokenEmit)
}

type tokenEmit func(key uint64, model string, at time.Time, t Tokens)

type TokenCounter struct {
	switchFile string
	stateFile  string
	sources    []tokenSource

	scanning sync.Mutex
	mu       sync.Mutex
	state    tokenState
	loaded   bool
	busy     bool
	last     time.Time
	saved    time.Time
	unsaved  bool
}

func NewTokenCounter(home, configDir, dataDir string) *TokenCounter {
	dir := func(env, fallback string) string {
		if v := os.Getenv(env); v != "" {
			return v
		}
		return filepath.Join(home, fallback)
	}
	codex := dir("CODEX_HOME", ".codex")
	return &TokenCounter{
		switchFile: aiSwitchFile(configDir),
		stateFile:  filepath.Join(dataDir, "tokens.v1"),
		sources: []tokenSource{
			{provider: "claude", dirs: []string{filepath.Join(dir("CLAUDE_CONFIG_DIR", ".claude"), "projects")},
				markers: [][]byte{[]byte(`"usage"`)}, parse: parseClaudeTokens},
			{provider: "codex", dirs: []string{filepath.Join(codex, "sessions"), filepath.Join(codex, "archived_sessions")},
				markers: [][]byte{[]byte(`"token_count"`), []byte(`"token_usage_record"`), []byte(`"turn_context"`), []byte(`"session_meta"`)},
				parse:   parseCodexTokens},
			{provider: "grok", dirs: []string{filepath.Join(dir("GROK_HOME", ".grok"), "sessions")}, file: "updates.jsonl",
				markers: [][]byte{[]byte(`"turn_completed"`)}, parse: parseGrokTokens},
		},
	}
}

func (c *TokenCounter) enabled() bool {
	_, err := os.Stat(c.switchFile)
	return err == nil
}

func (c *TokenCounter) Run() {
	for {
		if c.enabled() {
			c.scan(time.Now())
		}
		time.Sleep(tokenScanEvery)
	}
}

func (c *TokenCounter) scan(now time.Time) {
	c.scanning.Lock()
	defer c.scanning.Unlock()
	c.mu.Lock()
	c.busy = true
	if !c.loaded {
		c.state, c.loaded = loadTokenState(c.stateFile), true
	}
	c.mu.Unlock()
	cutoff := now.Add(-aiKeep).Unix()
	seen := map[uint64]bool{}
	var read int64
	complete := true
	for _, source := range c.sources {
		for _, dir := range source.dirs {
			err := filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
				if err != nil {
					if !errors.Is(err, fs.ErrNotExist) {
						complete = false
					}
					return nil
				}
				if d.IsDir() || !source.matches(d.Name()) {
					return nil
				}
				id := hashKey(path)
				seen[id] = true
				info, err := d.Info()
				if err != nil || info.ModTime().Unix() < cutoff {
					return nil
				}
				n, err := c.readFile(source, id, path, info, cutoff)
				read += n
				if err != nil && !errors.Is(err, fs.ErrNotExist) {
					complete = false
				}
				return nil
			})
			if err != nil {
				complete = false
			}
		}
	}
	c.mu.Lock()
	for id := range c.state.Files {
		if complete && !seen[id] {
			delete(c.state.Files, id)
		}
	}
	for id, r := range c.state.Records {
		if r.At < cutoff {
			delete(c.state.Records, id)
		}
	}
	c.busy, c.last = false, now
	var data []byte
	c.unsaved = c.unsaved || read > 0
	if c.unsaved && (read > 16<<20 || now.Sub(c.saved) >= tokenScanEvery-tokenScanPause) {
		c.unsaved, c.saved = false, now
		var buf bytes.Buffer
		if err := gob.NewEncoder(&buf).Encode(c.state); err == nil {
			data = buf.Bytes()
		}
	}
	c.mu.Unlock()
	if data != nil {
		if err := replaceFile(c.stateFile, data); err != nil {
			log.Printf("tokens: %v", err)
		}
	}
}

func replaceFile(path string, data []byte) error {
	tmp := path + ".new"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func loadTokenState(path string) tokenState {
	var st tokenState
	if data, err := os.ReadFile(path); err == nil {
		if gob.NewDecoder(bytes.NewReader(data)).Decode(&st) != nil {
			st = tokenState{}
		}
	}
	if st.Files == nil {
		st.Files = map[uint64]tokenFile{}
	}
	if st.Records == nil {
		st.Records = map[uint64]tokenRecord{}
	}
	return st
}

func (s *tokenSource) matches(name string) bool {
	if s.file != "" {
		return name == s.file
	}
	return strings.HasSuffix(name, ".jsonl") || strings.HasSuffix(name, ".jsonl.zst")
}

func (s *tokenSource) wants(line []byte) bool {
	return slices.ContainsFunc(s.markers, func(m []byte) bool { return bytes.Contains(line, m) })
}

func (c *TokenCounter) readFile(source tokenSource, id uint64, path string, info fs.FileInfo, cutoff int64) (int64, error) {
	c.mu.Lock()
	file := c.state.Files[id]
	c.mu.Unlock()
	size, mtime := info.Size(), info.ModTime().UnixNano()
	if file.Size == size && file.MTime == mtime {
		return 0, nil
	}
	packed := strings.HasSuffix(path, ".zst")
	if packed || size < file.Offset {
		file = tokenFile{}
	}
	f, err := os.Open(path)
	if err != nil {
		return 0, err
	}
	defer f.Close()
	if _, err := f.Seek(file.Offset, io.SeekStart); err != nil {
		return 0, err
	}
	var in io.Reader = f
	if packed {
		z, err := zstd.NewReader(f, zstd.WithDecoderConcurrency(1), zstd.WithDecoderLowmem(true))
		if err != nil {
			return 0, err
		}
		defer z.Close()
		in = z
	}
	start := file.Offset
	type found struct {
		key   uint64
		model string
		at    int64
		t     Tokens
	}
	var batch []found
	emit := func(key uint64, model string, at time.Time, t Tokens) {
		if at.Unix() >= cutoff && t.sum() > 0 {
			batch = append(batch, found{key, source.provider + " " + model, at.Unix(), t})
		}
	}
	reader := bufio.NewReaderSize(in, 256<<10)
	for {
		line, n, err := readLine(reader)
		if err == io.EOF {
			break
		}
		if err != nil {
			return 0, err
		}
		file.Offset += n
		if source.wants(line) {
			source.parse(line, &file.Codex, emit)
		}
	}
	file.Size, file.MTime = size, mtime
	c.mu.Lock()
	defer c.mu.Unlock()
	for _, r := range batch {
		old, ok := c.state.Records[r.key]
		if !ok {
			old = tokenRecord{At: r.at, Model: c.model(r.model)}
		}
		old.At = min(old.At, r.at)
		old.raise(r.t)
		c.state.Records[r.key] = old
	}
	c.state.Files[id] = file
	return file.Offset - start, nil
}

func (c *TokenCounter) model(name string) uint16 {
	if i := slices.Index(c.state.Models, name); i >= 0 {
		return uint16(i)
	}
	if len(c.state.Models) >= 1<<16-1 {
		return 0
	}
	c.state.Models = append(c.state.Models, name)
	return uint16(len(c.state.Models) - 1)
}

func readLine(r *bufio.Reader) (line []byte, n int64, err error) {
	part, err := r.ReadSlice('\n')
	if err == nil {
		return part, int64(len(part)), nil
	}
	n = int64(len(part))
	line = slices.Clone(part)
	for errors.Is(err, bufio.ErrBufferFull) {
		part, err = r.ReadSlice('\n')
		n += int64(len(part))
		if n <= tokenMaxLine {
			line = append(line, part...)
		}
	}
	if n > tokenMaxLine {
		line = nil
	}
	return line, n, err
}

func hashKey(parts ...string) uint64 {
	h := fnv.New64a()
	for _, p := range parts {
		io.WriteString(h, p)
		h.Write([]byte{0})
	}
	return h.Sum64()
}

type claudeLine struct {
	Type      string    `json:"type"`
	Timestamp time.Time `json:"timestamp"`
	RequestID string    `json:"requestId"`
	UUID      string    `json:"uuid"`
	Message   struct {
		ID    string `json:"id"`
		Model string `json:"model"`
		Usage *struct {
			claudeTokens
			Iterations []struct {
				Type  string `json:"type"`
				Model string `json:"model"`
				claudeTokens
			} `json:"iterations"`
		} `json:"usage"`
	} `json:"message"`
}

type claudeTokens struct {
	Input      uint64 `json:"input_tokens"`
	Output     uint64 `json:"output_tokens"`
	CacheRead  uint64 `json:"cache_read_input_tokens"`
	CacheWrite uint64 `json:"cache_creation_input_tokens"`
}

func (t claudeTokens) tokens() Tokens {
	return Tokens{Input: t.Input, CacheRead: t.CacheRead, CacheWrite: t.CacheWrite, Output: t.Output}
}

func parseClaudeTokens(line []byte, _ *codexState, emit tokenEmit) {
	var l claudeLine
	if json.Unmarshal(line, &l) != nil || l.Type != "assistant" || l.Message.Usage == nil || l.Timestamp.IsZero() {
		return
	}
	model := l.Message.Model
	if model == "" || model == "<synthetic>" {
		return
	}
	id := []string{"claude", l.Message.ID, l.RequestID}
	if l.Message.ID == "" && l.RequestID == "" {
		id = []string{"claude", l.UUID, l.Timestamp.String()}
	}
	emit(hashKey(id...), model, l.Timestamp, l.Message.Usage.tokens())
	for i, it := range l.Message.Usage.Iterations {
		if it.Type == "advisor_message" && it.Model != "" && it.Model != "<synthetic>" {
			emit(hashKey(append(id, "advisor", string(rune('0'+i)))...), it.Model, l.Timestamp, it.tokens())
		}
	}
}

type codexTokens struct {
	Input      int64 `json:"input_tokens"`
	Cached     int64 `json:"cached_input_tokens"`
	CacheWrite int64 `json:"cache_write_input_tokens"`
	Output     int64 `json:"output_tokens"`
}

func (t codexTokens) valid() bool {
	return t.Cached >= 0 && t.CacheWrite >= 0 && t.Output >= 0 && t.Cached+t.CacheWrite <= t.Input
}

func (t codexTokens) minus(o codexTokens) codexTokens {
	return codexTokens{t.Input - o.Input, t.Cached - o.Cached, t.CacheWrite - o.CacheWrite, t.Output - o.Output}
}

func (t codexTokens) plus(o codexTokens) codexTokens {
	return codexTokens{t.Input + o.Input, t.Cached + o.Cached, t.CacheWrite + o.CacheWrite, t.Output + o.Output}
}

func (t codexTokens) below(o codexTokens) bool {
	return t.Input < o.Input || t.Cached < o.Cached || t.CacheWrite < o.CacheWrite || t.Output < o.Output
}

func (t codexTokens) tokens() Tokens {
	return Tokens{Input: uint64(t.Input - t.Cached - t.CacheWrite), CacheRead: uint64(t.Cached), CacheWrite: uint64(t.CacheWrite), Output: uint64(t.Output)}
}

type codexState struct {
	Session  string
	Model    string
	Seen     bool
	Ledger   bool
	Copying  bool
	Anchor   time.Time
	HasTotal bool
	Total    codexTokens
	TotalAt  time.Time
	Last     codexTokens
}

const codexCopyGap = time.Second

func (s *codexState) copied(at time.Time) bool {
	if !s.Copying {
		return false
	}
	if at.Sub(s.Anchor) < codexCopyGap {
		s.Anchor = at
		return true
	}
	s.Copying = false
	return false
}

func (s *codexState) rebase(total codexTokens, at time.Time) {
	s.Total, s.HasTotal = total, true
	if at.After(s.TotalAt) {
		s.TotalAt = at
	}
}

type codexLine struct {
	Type      string    `json:"type"`
	Timestamp time.Time `json:"timestamp"`
	Payload   struct {
		Type       string          `json:"type"`
		ID         string          `json:"id"`
		SessionID  string          `json:"session_id"`
		Model      string          `json:"model"`
		ResponseID string          `json:"response_id"`
		ForkedFrom string          `json:"forked_from_id"`
		Source     json.RawMessage `json:"source"`
		Usage      *codexTokens    `json:"usage"`
		Info       *struct {
			Total *codexTokens `json:"total_token_usage"`
			Last  *codexTokens `json:"last_token_usage"`
		} `json:"info"`
	} `json:"payload"`
}

func (l *codexLine) forked() bool {
	if l.Payload.ForkedFrom != "" {
		return true
	}
	var source struct {
		Subagent struct {
			Spawn struct {
				Parent string `json:"parent_thread_id"`
			} `json:"thread_spawn"`
		} `json:"subagent"`
	}
	return json.Unmarshal(l.Payload.Source, &source) == nil && source.Subagent.Spawn.Parent != ""
}

func parseCodexTokens(line []byte, st *codexState, emit tokenEmit) {
	var l codexLine
	if json.Unmarshal(line, &l) != nil {
		return
	}
	at := l.Timestamp
	switch {
	case l.Type == "session_meta":
		if !st.Seen {
			st.Seen, st.Session = true, cmp.Or(l.Payload.ID, l.Payload.SessionID)
			st.Copying, st.Anchor = l.forked() && !at.IsZero(), at
		}
	case l.Type == "turn_context":
		st.Ledger = false
		st.Model = cmp.Or(l.Payload.Model, st.Model)
	case at.IsZero() || st.Model == "":
	case l.Type == "token_usage_record":
		u := l.Payload.Usage
		if u == nil || !u.valid() || st.copied(at) || l.Payload.ResponseID == "" {
			return
		}
		st.Ledger = true
		st.rebase(st.Total.plus(*u), at)
		emit(hashKey("codex", st.Session, l.Payload.ResponseID), st.Model, at, u.tokens())
	case l.Payload.Type == "token_count" && l.Payload.Info != nil:
		st.count(l.Payload.Info.Total, l.Payload.Info.Last, at, emit)
	}
}

func (s *codexState) count(total, last *codexTokens, at time.Time, emit tokenEmit) {
	if total != nil && !total.valid() {
		return
	}
	if s.copied(at) || s.Ledger {
		if total != nil {
			s.rebase(*total, at)
		}
		return
	}
	before, had, beforeAt := s.Total, s.HasTotal, s.TotalAt
	if total != nil {
		s.rebase(*total, at)
	}
	if last == nil || !last.valid() || last.Input+last.Output == 0 {
		return
	}
	if total == nil {
		if *last == s.Last {
			return
		}
		s.rebase(before.plus(*last), at)
	} else {
		if had && *total == before {
			return
		}
		rest := total.minus(*last)
		fits := rest == before
		if !had || (total.below(before) && at.After(beforeAt)) {
			fits = rest.valid()
		}
		if *total != *last && !fits {
			if had && at.Before(beforeAt) {
				s.Total = before
			}
			return
		}
	}
	s.Last = *last
	key, _ := json.Marshal([]any{at.UnixMilli(), s.Total, *last})
	emit(hashKey("codex", s.Session, string(key)), s.Model, at, last.tokens())
}

type grokTokens struct {
	Input      uint64 `json:"inputTokens"`
	Output     uint64 `json:"outputTokens"`
	CacheRead  uint64 `json:"cachedReadTokens"`
	CacheWrite uint64 `json:"cacheCreationTokens"`
}

func (t grokTokens) tokens() Tokens {
	cached := min(t.CacheRead+t.CacheWrite, t.Input)
	return Tokens{Input: t.Input - cached, CacheRead: t.CacheRead, CacheWrite: t.CacheWrite, Output: t.Output}
}

func parseGrokTokens(line []byte, _ *codexState, emit tokenEmit) {
	var l struct {
		Timestamp float64 `json:"timestamp"`
		Params    struct {
			SessionID string `json:"sessionId"`
			Meta      struct {
				At int64 `json:"agentTimestampMs"`
			} `json:"_meta"`
			Update struct {
				Kind   string `json:"sessionUpdate"`
				Prompt string `json:"prompt_id"`
				Usage  *struct {
					grokTokens
					Models map[string]grokTokens `json:"modelUsage"`
				} `json:"usage"`
			} `json:"update"`
		} `json:"params"`
	}
	if json.Unmarshal(line, &l) != nil || l.Params.Update.Kind != "turn_completed" || l.Params.Update.Usage == nil {
		return
	}
	ms := l.Params.Meta.At
	if ms == 0 {
		ms = int64(l.Timestamp)
		if l.Timestamp < 1e12 {
			ms = int64(l.Timestamp * 1000)
		}
	}
	if ms <= 0 {
		return
	}
	models := l.Params.Update.Usage.Models
	if len(models) == 0 {
		models = map[string]grokTokens{"grok": l.Params.Update.Usage.grokTokens}
	}
	at := time.UnixMilli(ms)
	for model, t := range models {
		emit(hashKey("grok", l.Params.SessionID, l.Params.Update.Prompt, at.UTC().String(), model), model, at, t.tokens())
	}
}

func (c *TokenCounter) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	loc, err := zone(r)
	if err != nil {
		http.Error(w, "unknown time zone", http.StatusBadRequest)
		return
	}
	name := r.URL.Query().Get("range")
	if name != "day" && name != "week" && name != "month" {
		http.Error(w, "range must be day, week or month", http.StatusBadRequest)
		return
	}
	now := time.Now()
	on := c.enabled()
	c.mu.Lock()
	if on && !c.busy && (c.last.IsZero() || now.Sub(c.last) >= tokenScanPause || now.Before(c.last)) {
		c.busy = true
		go c.scan(now)
	}
	c.mu.Unlock()
	_, bars := edges(name, now.In(loc))
	writeJSON(w, c.usage(on, bars))
}

func (c *TokenCounter) usage(on bool, edges []int64) *TokenUsage {
	c.mu.Lock()
	defer c.mu.Unlock()
	out := &TokenUsage{V: 1, Enabled: on, Start: edges[0], End: edges[len(edges)-1], Providers: []TokenProvider{}}
	if !on {
		return out
	}
	out.Scanning = c.last.IsZero()
	names := map[string]string{"claude": "Claude", "codex": "Codex", "grok": "Grok Build"}
	for _, source := range c.sources {
		p := TokenProvider{ID: source.provider, Name: names[source.provider], Models: []TokenModel{}, Bars: []TokenBar{}}
		sums := make([]Tokens, len(edges)-1)
		models := map[string]uint64{}
		for _, r := range c.state.Records {
			provider, model, _ := strings.Cut(c.state.Models[r.Model], " ")
			if provider != p.ID || r.At < out.Start || r.At >= out.End {
				continue
			}
			i, exact := slices.BinarySearch(edges, r.At)
			if !exact {
				i--
			}
			sums[i].add(r.Tokens)
			p.Total.add(r.Tokens)
			models[model] += r.sum()
		}
		for i, t := range sums {
			if t.sum() > 0 {
				p.Bars = append(p.Bars, TokenBar{T: edges[i], End: edges[i+1], Tokens: t})
			}
		}
		for model, n := range models {
			p.Models = append(p.Models, TokenModel{model, n})
		}
		slices.SortFunc(p.Models, func(a, b TokenModel) int { return cmp.Or(cmp.Compare(b.Tokens, a.Tokens), cmp.Compare(a.Name, b.Name)) })
		p.Models = p.Models[:min(len(p.Models), tokenTopModels)]
		if len(p.Bars) > 0 {
			out.Providers = append(out.Providers, p)
		}
	}
	return out
}
