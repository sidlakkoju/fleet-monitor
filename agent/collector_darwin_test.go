package main

import (
	"encoding/json"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"testing"
	"time"
)

func rssKB(t *testing.T) int {
	t.Helper()
	b, err := exec.Command("/bin/ps", "-o", "rss=", "-p", strconv.Itoa(os.Getpid())).Output()
	if err != nil {
		t.Fatal(err)
	}
	n, _ := strconv.Atoi(strings.TrimSpace(string(b)))
	return n
}

func TestCollectDetail(t *testing.T) {
	c, err := NewCollector()
	if err != nil {
		t.Fatal(err)
	}
	defer c.Release()
	if _, err := c.Collect(true); err != nil {
		t.Fatal(err)
	}
	time.Sleep(time.Second)
	began := time.Now()
	s, err := c.Collect(true)
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("second sample took %v", time.Since(began))
	b, _ := json.MarshalIndent(s, "", " ")
	t.Log(string(b))
	if len(s.CPU.Cores) == 0 || s.CPU.Total < 0 || s.CPU.Total > 100 {
		t.Errorf("cpu %+v", s.CPU)
	}
	if s.Mem.Used == 0 || s.Mem.Used+s.Mem.Available != s.Mem.Total {
		t.Errorf("mem %+v", s.Mem)
	}
	if len(s.Disks) == 0 || s.Disks[0].Mount != "/" {
		t.Errorf("disks %+v", s.Disks)
	}
	if s.Procs == nil || len(s.Procs.Top) < topN || s.Procs.Total < len(s.Procs.Top) {
		t.Errorf("procs %+v", s.Procs)
	}
	light, err := c.Collect(false)
	if err != nil {
		t.Fatal(err)
	}
	if light.Procs != nil || light.GPUs != nil || light.Temps != nil || light.Fans != nil {
		t.Error("light sample carries detail sections")
	}
}

func TestNoLeak(t *testing.T) {
	if testing.Short() {
		t.Skip("slow")
	}
	c, err := NewCollector()
	if err != nil {
		t.Fatal(err)
	}
	run := func(collects, releases int) {
		for range collects {
			if _, err := c.Collect(true); err != nil {
				t.Fatal(err)
			}
		}
		for range releases {
			c.Release()
			if _, err := c.Collect(true); err != nil {
				t.Fatal(err)
			}
		}
		c.Release()
	}
	run(50, 5)
	base := rssKB(t)
	for range 3 {
		run(100, 10)
		t.Logf("rss %d KB, was %d KB", rssKB(t), base)
	}
	if grown := rssKB(t) - base; grown > 8<<10 {
		t.Errorf("rss grew by %d KB", grown)
	}
}

func TestParseCPUTime(t *testing.T) {
	for in, want := range map[string]time.Duration{
		"0:01.25":    1250 * time.Millisecond,
		"802:50.58":  802*time.Minute + 50580*time.Millisecond,
		"1:02:03":    time.Hour + 2*time.Minute + 3*time.Second,
		"2-01:00:00": 49 * time.Hour,
	} {
		if got, ok := parseCPUTime(in); !ok || (got-want).Abs() > time.Microsecond {
			t.Errorf("%s = %v, want %v", in, got, want)
		}
	}
	if _, ok := parseCPUTime("-"); ok {
		t.Error("accepted a dash")
	}
}

func TestNames(t *testing.T) {
	if got := procName("2.1.9", "/Users/x/.local/share/claude/versions/2.1.9"); got != "claude" {
		t.Error(got)
	}
	if got := procName("Google Chrome He", "/Applications/A.app/Contents/MacOS/Google Chrome Helper"); got != "Google Chrome Helper" {
		t.Error(got)
	}
	for name, want := range map[string]bool{"en0": false, "en12": false, "utun4": true, "awdl0": true, "bridge0": true, "anpi0": true, "ap1": true} {
		if isVirtual(name) != want {
			t.Error(name)
		}
	}
}

func TestCPUUsed(t *testing.T) {
	prev := map[int]time.Duration{1: 5 * time.Second, 2: cpuUnknown, 3: time.Hour}
	for pid, want := range map[int]time.Duration{1: time.Second, 2: 0, 3: 6 * time.Second, 4: 6 * time.Second} {
		if got := cpuUsed(prev, pid, 6*time.Second); got != want {
			t.Errorf("pid %d: %v, want %v", pid, got, want)
		}
	}
}
