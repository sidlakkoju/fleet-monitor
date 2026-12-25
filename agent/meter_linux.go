package main

import (
	"os"
	"path/filepath"
	"strings"
)

// What the sensors do not cover, as the outlet sees it: board, memory, drives,
// fans and pump at a steady guess, and the power supply's losses on all of it.
const (
	restWatts     = 30.0
	psuEfficiency = 0.90
)

type linuxMeter struct {
	col   linuxCollector // only its CPU counters
	rapl  []raplZone
	nvml  *nvml
	skip  int // readings to wait before trying the NVIDIA driver again
	gpuMJ map[int]uint64
}

// raplZone is one CPU package's energy counter. The kernel lets only root read
// it; deploy/70-fleet-agent-power.rules opens it to this user's group.
type raplZone struct {
	file string
	wrap uint64 // the counter restarts from 0 here
	last uint64
	ok   bool
}

func NewMeter() Meter {
	m := &linuxMeter{gpuMJ: map[int]uint64{}}
	dirs, _ := filepath.Glob("/sys/class/powercap/intel-rapl:*") // AMD uses the name too
	for _, d := range dirs {
		if strings.HasPrefix(readString(d+"/name"), "package") {
			m.rapl = append(m.rapl, raplZone{file: d + "/energy_uj", wrap: atou(readString(d + "/max_energy_range_uj"))})
		}
	}
	return m
}

func (m *linuxMeter) Parts() []Part {
	parts := []Part{
		{ID: "cpu", Name: "CPU", Source: "Package energy counter (RAPL)", Measured: true},
	}
	if hasNVIDIA() {
		parts = append(parts, Part{ID: "gpu", Name: "GPU", Source: "Board energy counter (NVML)", Measured: true})
	}
	return append(parts, Part{ID: "rest", Name: "Rest of system", Source: "30 W for board, memory, drives and fans, plus 10% power supply loss"})
}

func hasNVIDIA() bool {
	_, err := os.Stat("/proc/driver/nvidia/version")
	return err == nil
}

func (m *linuxMeter) Read(secs float64) Reading {
	var s Sample
	var r Reading
	if m.col.readCPU(&s) == nil {
		r.CPU = s.CPU.Total
	}
	if readMem(&s); s.Mem.Total > 0 {
		r.Mem = 100 * float64(s.Mem.Used) / float64(s.Mem.Total)
	}
	if b := readBattery(); b != nil {
		r.Power = stateOf(b)
	}
	cpu, cpuOK := m.readRAPL()
	gpu, gpuOK := m.readGPU(&r)
	if secs <= 0 {
		return r
	}
	// Without one of the counters the total would look complete but be too low.
	if r.HasPower = cpuOK && gpuOK; r.HasPower {
		r.Watts[partCPU], r.Watts[partGPU] = cpu/secs, gpu/secs
		r.Watts[partRest] = restOf(r.Watts[partCPU] + r.Watts[partGPU])
	}
	return r
}

func restOf(measured float64) float64 {
	return (measured+restWatts)/psuEfficiency - measured
}

// readRAPL returns the joules used since the last call.
func (m *linuxMeter) readRAPL() (joules float64, ok bool) {
	ok = len(m.rapl) > 0
	for i := range m.rapl {
		z := &m.rapl[i]
		text := readString(z.file)
		cur, had := atou(text), z.ok
		z.ok = text != ""
		if had && z.ok {
			joules += float64(counterDelta(cur, z.last, z.wrap)) / 1e6
		}
		z.last = cur
		ok = ok && had && z.ok
	}
	return joules, ok
}

// counterDelta is cur-last for a counter that restarts from 0 after wrap. A
// counter that was reset gives a huge value, which the recorder drops.
func counterDelta(cur, last, wrap uint64) uint64 {
	if cur >= last {
		return cur - last
	}
	return wrap - min(last, wrap) + cur
}

// readGPU keeps the driver open between readings. That costs about 25 MB, and
// opening it each time would double the CPU time.
func (m *linuxMeter) readGPU(r *Reading) (joules float64, ok bool) {
	if !hasNVIDIA() {
		return 0, true
	}
	if m.nvml == nil {
		if m.skip > 0 {
			m.skip--
			return 0, false
		}
		n, err := openNVML()
		if err != nil {
			m.skip = 20
			return 0, false
		}
		m.nvml = n
	}
	util, energy, ok := m.nvml.energy()
	if !ok {
		m.nvml.close()
		m.nvml, m.gpuMJ, m.skip = nil, map[int]uint64{}, 4
		return 0, false
	}
	r.GPU = &util
	for i, mj := range energy {
		last, had := m.gpuMJ[i]
		if m.gpuMJ[i] = mj; !had || mj < last {
			ok = false
			continue
		}
		joules += float64(mj-last) / 1000
	}
	return joules, ok
}
