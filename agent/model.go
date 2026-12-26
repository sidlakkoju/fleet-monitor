package main

// The wire format. docs/PROTOCOL.md describes every field; keep both in step.
// Optional sections are omitted when a machine cannot report them, or when they
// were not requested (see Sample.Detail).

type Sample struct {
	V      int       `json:"v"`      // protocol version, 1
	TS     int64     `json:"ts"`     // unix milliseconds
	Detail bool      `json:"detail"` // true when the detail-only sections were collected
	Host   Host      `json:"host"`
	CPU    CPU       `json:"cpu"`
	Mem    Mem       `json:"mem"`
	Disks  []Disk    `json:"disks"`
	DiskIO []DiskIO  `json:"diskIO"`
	Net    []NetIf   `json:"net"`
	Batt   *Battery  `json:"battery,omitempty"`
	GPUs   []GPU     `json:"gpus,omitempty"`  // detail only
	Temps  []Temp    `json:"temps,omitempty"` // detail only
	Fans   []Fan     `json:"fans,omitempty"`  // detail only
	Procs  *ProcList `json:"procs,omitempty"` // detail only
	Energy *Energy   `json:"energy,omitempty"`
}

type Host struct {
	Name     string `json:"name"`
	OS       string `json:"os"` // "linux" or "darwin"
	OSName   string `json:"osName"`
	Kernel   string `json:"kernel"`
	CPUModel string `json:"cpuModel"`
	Uptime   int64  `json:"uptime"` // seconds
	Agent    string `json:"agent"`  // agent version
}

type CPU struct {
	Total   float64    `json:"total"`             // 0-100, all cores
	Cores   []float64  `json:"cores"`             // 0-100 per logical core
	FreqMHz float64    `json:"freqMHz,omitempty"` // average current frequency
	Load    [3]float64 `json:"load"`              // 1, 5, 15 minutes
}

type Mem struct { // bytes
	Total     uint64 `json:"total"`
	Used      uint64 `json:"used"`
	Available uint64 `json:"available"`
	Cached    uint64 `json:"cached"`
	SwapTotal uint64 `json:"swapTotal"`
	SwapUsed  uint64 `json:"swapUsed"`
}

type Disk struct { // bytes
	Mount  string `json:"mount"`
	Device string `json:"device"`
	FS     string `json:"fs"`
	Total  uint64 `json:"total"`
	Used   uint64 `json:"used"`
	Free   uint64 `json:"free"`
}

type DiskIO struct { // bytes per second
	Device string  `json:"device"`
	Read   float64 `json:"read"`
	Write  float64 `json:"write"`
}

type NetIf struct {
	Name    string  `json:"name"`
	RX      float64 `json:"rx"` // bytes per second received
	TX      float64 `json:"tx"`
	RXTotal uint64  `json:"rxTotal"` // bytes since boot
	TXTotal uint64  `json:"txTotal"`
	Virtual bool    `json:"virtual"` // tunnels and bridges; leave out of machine totals
}

type Battery struct {
	Percent  float64  `json:"percent"`
	State    string   `json:"state"`              // charging, discharging, full, ac
	Minutes  *int     `json:"minutes,omitempty"`  // to empty or to full, when known
	Watts    *float64 `json:"watts,omitempty"`    // positive while discharging
	Cycles   *int     `json:"cycles,omitempty"`   //
	HealthPc *float64 `json:"healthPc,omitempty"` // capacity vs design, percent
}

type GPU struct {
	Name       string   `json:"name"`
	Util       float64  `json:"util"`               // 0-100
	MemUsed    uint64   `json:"memUsed,omitempty"`  // bytes
	MemTotal   uint64   `json:"memTotal,omitempty"` // bytes; 0/absent when memory is unified
	Unified    bool     `json:"unified,omitempty"`  // memUsed is part of system memory
	TempC      *float64 `json:"tempC,omitempty"`
	Watts      *float64 `json:"watts,omitempty"`
	WattsLimit *float64 `json:"wattsLimit,omitempty"`
	FanPc      *float64 `json:"fanPc,omitempty"`
	ClockMHz   *float64 `json:"clockMHz,omitempty"`
}

type Temp struct {
	Label string  `json:"label"`
	C     float64 `json:"c"`
}

type Fan struct {
	Label string  `json:"label"`
	RPM   float64 `json:"rpm"`
}

type ProcList struct {
	Total int    `json:"total"` // all processes on the machine
	Top   []Proc `json:"top"`   // union of the top topN by CPU and the top topN by memory
}

type Proc struct {
	PID  int     `json:"pid"`
	Name string  `json:"name"`
	User string  `json:"user"`
	CPU  float64 `json:"cpu"` // percent of one core, so it can exceed 100
	Mem  uint64  `json:"mem"` // resident bytes
}

const topN = 30

// Collector reads one machine. The hub serialises every call, so
// implementations need no locking of their own.
type Collector interface {
	// Collect returns a sample whose rates cover the time since the previous
	// Collect. The first call after New or Release has nothing to compare with
	// and reports zero rates. GPU, temperature, fan and process work may only
	// happen when detail is true.
	Collect(detail bool) (*Sample, error)
	// Release drops the previous counters and closes GPU or sensor handles.
	// It is called when the last client leaves; nothing may run after it.
	Release()
}
