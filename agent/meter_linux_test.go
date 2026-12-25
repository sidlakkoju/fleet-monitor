package main

import "testing"

func TestCounterDelta(t *testing.T) {
	for _, c := range []struct{ cur, last, wrap, want uint64 }{
		{150, 100, 1000, 50}, {20, 990, 1000, 30}, {5, 5, 1000, 0},
	} {
		if got := counterDelta(c.cur, c.last, c.wrap); got != c.want {
			t.Errorf("counterDelta(%d, %d) = %d, want %d", c.cur, c.last, got, c.want)
		}
	}
}

func TestRestOf(t *testing.T) {
	near(t, "idle", restOf(60), 40, 0.001) // (60+30)/0.9 = 100 W at the outlet
}
