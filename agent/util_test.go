package main

import (
	"math/rand/v2"
	"slices"
	"testing"
)

func TestPickTopIsTheUnion(t *testing.T) {
	for range 200 {
		all := make([]Proc, rand.IntN(120))
		for i := range all {
			all[i] = Proc{PID: i + 1, CPU: float64(rand.IntN(5)), Mem: uint64(rand.IntN(1e6))}
		}
		want := map[int]bool{}
		s := slices.Clone(all)
		slices.SortFunc(s, func(a, b Proc) int { return int(b.Mem) - int(a.Mem) })
		for _, p := range s[:min(topN, len(s))] {
			want[p.PID] = true
		}
		got := map[int]bool{}
		for _, p := range pickTop(all) {
			if got[p.PID] {
				t.Fatal("duplicate")
			}
			got[p.PID] = true
		}
		if len(all) > 0 && len(got) < min(topN, len(all)) {
			t.Fatal("too few")
		}
		for pid := range want {
			if !got[pid] {
				t.Fatalf("missing pid %d from the memory top", pid)
			}
		}
	}
}
