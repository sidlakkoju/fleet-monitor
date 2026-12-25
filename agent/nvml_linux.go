package main

import (
	"bytes"
	"errors"
	"unsafe"

	"github.com/ebitengine/purego"
)

// nvml is a minimal binding to NVIDIA's management library, loaded at run time
// so one binary works with and without the driver. It is initialised only while
// a client is on the detail screen.
type nvml struct {
	lib     uintptr
	devices []nvmlDevice
}

type nvmlDevice struct {
	handle uintptr
	name   string
}

type nvmlUtil struct{ gpu, mem uint32 }

type nvmlMem struct{ total, free, used uint64 }

var nv struct {
	init, shutdown    func() int32
	count             func(*uint32) int32
	byIndex           func(uint32, *uintptr) int32
	name              func(uintptr, *byte, uint32) int32
	util              func(uintptr, *nvmlUtil) int32
	mem               func(uintptr, *nvmlMem) int32
	temp              func(uintptr, int32, *uint32) int32
	power, limit, fan func(uintptr, *uint32) int32
	clock             func(uintptr, int32, *uint32) int32
}

func openNVML() (*nvml, error) {
	lib, err := purego.Dlopen("libnvidia-ml.so.1", purego.RTLD_NOW|purego.RTLD_LOCAL)
	if err != nil {
		return nil, err
	}
	for fn, sym := range map[any]string{
		&nv.init: "nvmlInit_v2", &nv.shutdown: "nvmlShutdown",
		&nv.count: "nvmlDeviceGetCount_v2", &nv.byIndex: "nvmlDeviceGetHandleByIndex_v2",
		&nv.name: "nvmlDeviceGetName", &nv.util: "nvmlDeviceGetUtilizationRates",
		&nv.mem: "nvmlDeviceGetMemoryInfo", &nv.temp: "nvmlDeviceGetTemperature",
		&nv.power: "nvmlDeviceGetPowerUsage", &nv.limit: "nvmlDeviceGetEnforcedPowerLimit",
		&nv.fan: "nvmlDeviceGetFanSpeed", &nv.clock: "nvmlDeviceGetClockInfo",
	} {
		addr, err := purego.Dlsym(lib, sym)
		if err != nil {
			purego.Dlclose(lib)
			return nil, err
		}
		purego.RegisterFunc(fn, addr)
	}
	if nv.init() != 0 {
		purego.Dlclose(lib)
		return nil, errors.New("nvmlInit failed")
	}
	n := &nvml{lib: lib}
	var count uint32
	nv.count(&count)
	for i := range count {
		var d nvmlDevice
		if nv.byIndex(i, &d.handle) != 0 {
			continue
		}
		var buf [96]byte
		if nv.name(d.handle, unsafe.SliceData(buf[:]), uint32(len(buf))) == 0 {
			d.name = string(buf[:max(0, bytes.IndexByte(buf[:], 0))])
		}
		n.devices = append(n.devices, d)
	}
	return n, nil
}

// close also unloads the library, which would otherwise keep about 25 MB resident.
func (n *nvml) close() {
	nv.shutdown()
	purego.Dlclose(n.lib)
}

func (n *nvml) read() []GPU {
	var out []GPU
	for _, d := range n.devices {
		var u nvmlUtil
		if nv.util(d.handle, &u) != 0 {
			continue
		}
		g := GPU{Name: d.name, Util: float64(u.gpu)}
		var m nvmlMem
		if nv.mem(d.handle, &m) == 0 {
			g.MemUsed, g.MemTotal = m.used, m.total
		}
		var v uint32
		if nv.temp(d.handle, 0, &v) == 0 { // NVML_TEMPERATURE_GPU
			g.TempC = ptr(float64(v))
		}
		if nv.power(d.handle, &v) == 0 {
			g.Watts = ptr(round1(float64(v) / 1000))
		}
		if nv.limit(d.handle, &v) == 0 {
			g.WattsLimit = ptr(round1(float64(v) / 1000))
		}
		if nv.fan(d.handle, &v) == 0 {
			g.FanPc = ptr(float64(v))
		}
		if nv.clock(d.handle, 0, &v) == 0 { // NVML_CLOCK_GRAPHICS
			g.ClockMHz = ptr(float64(v))
		}
		out = append(out, g)
	}
	return out
}

func ptr[T any](v T) *T { return &v }
