package main

// Apple's adapters lose about a tenth between the outlet and the Mac.
const chargerEfficiency = 0.90

type darwinMeter struct {
	col   darwinCollector // only its CPU counters
	power powerSensors
	watts float64 // at the last reading
	ok    bool
}

func NewMeter() Meter { return &darwinMeter{power: openPowerSensors()} }

func (m *darwinMeter) Parts() []Part {
	return []Part{
		{ID: "system", Name: "Whole Mac", Source: "Total system power sensor (SMC)", Measured: true},
		{ID: "rest", Name: "Charger loss", Source: "10% lost in the power adapter, also for energy stored in the battery first"},
	}
}

func (m *darwinMeter) Read(secs float64) Reading {
	var r Reading
	var cpu CPU
	var mem Mem
	if m.col.readCPU(&cpu) == nil {
		r.CPU = cpu.Total
	}
	if readMem(&mem) == nil && mem.Total > 0 {
		r.Mem = 100 * float64(mem.Used) / float64(mem.Total)
	}
	if b := readBattery(); b != nil {
		r.Power = stateOf(b)
	}
	r.GPU = m.power.gpuUtil()
	// The sensor gives the power of the last second, so take the line between
	// the two readings.
	watts, ok := m.power.systemWatts()
	if r.HasPower = ok && m.ok; r.HasPower {
		r.Watts[partSystem] = (watts + m.watts) / 2
		r.Watts[partRest] = r.Watts[partSystem] * (1/chargerEfficiency - 1)
	}
	m.watts, m.ok = watts, ok
	return r
}
