package main

import (
	"cmp"
	"math"
	"slices"
)

// delta is cur-prev, or 0 when a counter went backwards (reset or reused).
func delta(cur, prev uint64) float64 {
	if cur < prev {
		return 0
	}
	return float64(cur - prev)
}

func rate(cur, prev uint64, secs float64) float64 { return math.Round(delta(cur, prev) / secs) }

func round1(v float64) float64 { return math.Round(v*10) / 10 }

// pickTop returns the union of the topN by CPU and the topN by memory,
// busiest first. It reorders all.
func pickTop(all []Proc) []Proc {
	byMem := func(a, b Proc) int { return cmp.Or(cmp.Compare(b.Mem, a.Mem), cmp.Compare(a.PID, b.PID)) }
	byCPU := func(a, b Proc) int { return cmp.Or(cmp.Compare(b.CPU, a.CPU), byMem(a, b)) }
	slices.SortFunc(all, byCPU)
	n := min(topN, len(all))
	top := slices.Clone(all[:n])
	rest := all[n:]
	slices.SortFunc(rest, byMem)
	// Anything in the memory top is either already taken or near the front of rest.
	floor := slices.SortedFunc(slices.Values(top), byMem)
	for i, j := 0, 0; i+j < n && j < len(rest); {
		if i < len(floor) && byMem(floor[i], rest[j]) < 0 {
			i++
		} else {
			top = append(top, rest[j])
			j++
		}
	}
	return top
}

func ptr[T any](v T) *T { return &v }
