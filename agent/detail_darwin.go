package main

/*
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdlib.h>
#include <string.h>

typedef struct __IOHIDEventSystemClient *fm_hid_client;
typedef struct __IOHIDServiceClient *fm_hid_service;
typedef struct __IOHIDEvent *fm_hid_event;
extern fm_hid_client IOHIDEventSystemClientCreate(CFAllocatorRef);
extern int IOHIDEventSystemClientSetMatching(fm_hid_client, CFDictionaryRef);
extern CFArrayRef IOHIDEventSystemClientCopyServices(fm_hid_client);
extern CFTypeRef IOHIDServiceClientCopyProperty(fm_hid_service, CFStringRef);
extern fm_hid_event IOHIDServiceClientCopyEvent(fm_hid_service, int64_t, int32_t, int64_t);
extern double IOHIDEventGetFloatValue(fm_hid_event, int32_t);

enum { FM_CPU, FM_GPU, FM_SSD, FM_BATTERY, FM_GROUPS };
enum { FM_HID_TEMPERATURE = 15, FM_MAX_SENSORS = 128 };

typedef struct { double sum, peak; int count; } fm_group;

typedef struct {
	fm_hid_client client;
	int count;
	struct { fm_hid_service service; int group; } sensors[FM_MAX_SENSORS];
} fm_hid;

static void fm_add(fm_group *g, double c) {
	if (!(c > 1 && c < 130)) return;
	if (!g->count || c > g->peak) g->peak = c;
	g->sum += c;
	g->count++;
}

static int fm_hid_group(CFStringRef name) {
	if (CFStringHasPrefix(name, CFSTR("pACC")) || CFStringHasPrefix(name, CFSTR("eACC"))) return FM_CPU;
	if (CFStringHasPrefix(name, CFSTR("GPU MTR"))) return FM_GPU;
	if (CFStringHasPrefix(name, CFSTR("NAND"))) return FM_SSD;
	if (CFStringFind(name, CFSTR("battery"), kCFCompareCaseInsensitive).location != kCFNotFound) return FM_BATTERY;
	return -1;
}

static fm_hid *fm_hid_open(void) {
	fm_hid *h = calloc(1, sizeof *h);
	h->client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
	if (!h->client) return h;
	int page = 0xff00, usage = 5;
	CFNumberRef p = CFNumberCreate(NULL, kCFNumberIntType, &page), u = CFNumberCreate(NULL, kCFNumberIntType, &usage);
	const void *keys[] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")}, *values[] = {p, u};
	CFDictionaryRef match = CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	IOHIDEventSystemClientSetMatching(h->client, match);
	CFArrayRef services = IOHIDEventSystemClientCopyServices(h->client);
	for (CFIndex i = 0; services && i < CFArrayGetCount(services) && h->count < FM_MAX_SENSORS; i++) {
		fm_hid_service s = (fm_hid_service)CFArrayGetValueAtIndex(services, i);
		CFTypeRef name = IOHIDServiceClientCopyProperty(s, CFSTR("Product"));
		if (!name) continue;
		int group = CFGetTypeID(name) == CFStringGetTypeID() ? fm_hid_group(name) : -1;
		CFRelease(name);
		if (group < 0) continue;
		CFRetain(s);
		h->sensors[h->count].service = s;
		h->sensors[h->count++].group = group;
	}
	if (services) CFRelease(services);
	CFRelease(match);
	CFRelease(p);
	CFRelease(u);
	return h;
}

static void fm_hid_read(fm_hid *h, fm_group *groups) {
	for (int i = 0; i < h->count; i++) {
		fm_hid_event e = IOHIDServiceClientCopyEvent(h->sensors[i].service, FM_HID_TEMPERATURE, 0, 0);
		if (!e) continue;
		fm_add(&groups[h->sensors[i].group], IOHIDEventGetFloatValue(e, FM_HID_TEMPERATURE << 16));
		CFRelease(e);
	}
}

static void fm_hid_close(fm_hid *h) {
	for (int i = 0; i < h->count; i++) CFRelease(h->sensors[i].service);
	if (h->client) CFRelease(h->client);
	free(h);
}

typedef struct {
	uint32_t key;
	uint8_t version[8], limits[16];
	uint32_t size, type;
	uint8_t attributes, pad[3], result, status, command, pad2;
	uint32_t index;
	uint8_t bytes[32];
} fm_smc_msg;
_Static_assert(sizeof(fm_smc_msg) == 80, "AppleSMC message size");

typedef struct { uint32_t key; int group; } fm_smc_key;

#define FM_KEY(a, b, c, d) ((uint32_t)(a) << 24 | (uint32_t)(b) << 16 | (uint32_t)(c) << 8 | (uint32_t)(d))
#define FM_FLT FM_KEY('f', 'l', 't', ' ')

static int fm_smc_call(io_connect_t c, fm_smc_msg *in, fm_smc_msg *out) {
	size_t size = sizeof *out;
	return IOConnectCallStructMethod(c, 2, in, sizeof *in, out, &size) == KERN_SUCCESS && out->result == 0;
}

static io_connect_t fm_smc_open(void) {
	io_connect_t c = 0;
	io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
	if (!s) return 0;
	if (IOServiceOpen(s, mach_task_self(), 0, &c) != KERN_SUCCESS) c = 0;
	IOObjectRelease(s);
	return c;
}

static int fm_smc_read(io_connect_t c, uint32_t key, uint32_t size, uint8_t *bytes) {
	fm_smc_msg in = {.key = key, .size = size, .command = 5}, out = {0};
	if (!fm_smc_call(c, &in, &out)) return 0;
	memcpy(bytes, out.bytes, size);
	return 1;
}

static int fm_smc_float(io_connect_t c, uint32_t key, float *v) {
	return fm_smc_read(c, key, sizeof *v, (uint8_t *)v);
}

static int fm_smc_is_float(io_connect_t c, uint32_t key) {
	fm_smc_msg in = {.key = key, .command = 9}, out = {0};
	return fm_smc_call(c, &in, &out) && out.type == FM_FLT && out.size == 4;
}

static int fm_smc_find(io_connect_t c, fm_smc_key *out, int max) {
	uint8_t b[4];
	if (!fm_smc_read(c, FM_KEY('#', 'K', 'E', 'Y'), 4, b)) return 0;
	uint32_t total = FM_KEY(b[0], b[1], b[2], b[3]);
	int n = 0;
	for (uint32_t i = 0; i < total && n < max; i++) {
		fm_smc_msg in = {.command = 8, .index = i}, info = {0};
		if (!fm_smc_call(c, &in, &info)) continue;
		uint32_t kind = info.key >> 16;
		int group = kind == ('T' << 8 | 'p') || kind == ('T' << 8 | 'e') ? FM_CPU : kind == ('T' << 8 | 'g') ? FM_GPU : -1;
		if (group < 0 || !fm_smc_is_float(c, info.key)) continue;
		out[n++] = (fm_smc_key){info.key, group};
	}
	return n;
}

static void fm_smc_temps(io_connect_t c, const fm_smc_key *keys, int n, fm_group *groups) {
	fm_group found[FM_GROUPS] = {0};
	for (int i = 0; i < n; i++) {
		float v;
		if (!groups[keys[i].group].count && fm_smc_float(c, keys[i].key, &v)) fm_add(&found[keys[i].group], v);
	}
	for (int g = 0; g < FM_GROUPS; g++)
		if (!groups[g].count) groups[g] = found[g];
}

static int fm_smc_fans(io_connect_t c, float *rpm, int max) {
	uint8_t count = 0;
	if (!fm_smc_read(c, FM_KEY('F', 'N', 'u', 'm'), 1, &count)) return 0;
	int n = 0;
	for (int i = 0; i < count && n < max && i < 10; i++) {
		uint32_t key = FM_KEY('F', '0' + i, 'A', 'c');
		if (!fm_smc_is_float(c, key) || !fm_smc_float(c, key, &rpm[n])) break;
		n++;
	}
	return n;
}

static io_service_t fm_gpu_open(void) {
	return IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"));
}

static int fm_gpu_read(io_service_t s, char *name, int size, int64_t *util, int64_t *mem) {
	*util = *mem = -1;
	name[0] = 0;
	CFTypeRef model = IORegistryEntryCreateCFProperty(s, CFSTR("model"), NULL, 0);
	if (model) {
		if (CFGetTypeID(model) == CFStringGetTypeID()) CFStringGetCString(model, name, size, kCFStringEncodingUTF8);
		CFRelease(model);
	}
	CFTypeRef stats = IORegistryEntryCreateCFProperty(s, CFSTR("PerformanceStatistics"), NULL, 0);
	if (!stats) return 0;
	if (CFGetTypeID(stats) == CFDictionaryGetTypeID()) {
		CFTypeRef u = CFDictionaryGetValue(stats, CFSTR("Device Utilization %"));
		CFTypeRef m = CFDictionaryGetValue(stats, CFSTR("In use system memory"));
		if (u) CFNumberGetValue(u, kCFNumberSInt64Type, util);
		if (m) CFNumberGetValue(m, kCFNumberSInt64Type, mem);
	}
	CFRelease(stats);
	return *util >= 0;
}

enum { FM_MAX_STEPS = 64 };

typedef struct {
	CFTypeRef subscription;
	CFMutableDictionaryRef channels;
	CFDictionaryRef last;
	double mhz[2][FM_MAX_STEPS];
	int steps[2];
} fm_freq;

static struct {
	int tried, ok;
	CFMutableDictionaryRef (*copyChannels)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
	CFTypeRef (*subscribe)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
	CFDictionaryRef (*sample)(CFTypeRef, CFMutableDictionaryRef, CFTypeRef);
	CFDictionaryRef (*delta)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
	CFStringRef (*channelName)(CFDictionaryRef);
	int (*stateCount)(CFDictionaryRef);
	CFStringRef (*stateName)(CFDictionaryRef, int);
	int64_t (*residency)(CFDictionaryRef, int);
} fm_ior;

static int fm_ior_load(void) {
	if (fm_ior.tried) return fm_ior.ok;
	fm_ior.tried = 1;
	void *lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY);
	if (!lib) return 0;
	*(void **)&fm_ior.copyChannels = dlsym(lib, "IOReportCopyChannelsInGroup");
	*(void **)&fm_ior.subscribe = dlsym(lib, "IOReportCreateSubscription");
	*(void **)&fm_ior.sample = dlsym(lib, "IOReportCreateSamples");
	*(void **)&fm_ior.delta = dlsym(lib, "IOReportCreateSamplesDelta");
	*(void **)&fm_ior.channelName = dlsym(lib, "IOReportChannelGetChannelName");
	*(void **)&fm_ior.stateCount = dlsym(lib, "IOReportStateGetCount");
	*(void **)&fm_ior.stateName = dlsym(lib, "IOReportStateGetNameForIndex");
	*(void **)&fm_ior.residency = dlsym(lib, "IOReportStateGetResidency");
	fm_ior.ok = fm_ior.copyChannels && fm_ior.subscribe && fm_ior.sample && fm_ior.delta && fm_ior.channelName &&
		fm_ior.stateCount && fm_ior.stateName && fm_ior.residency;
	return fm_ior.ok;
}

static int fm_freq_table(io_registry_entry_t pmgr, CFStringRef key, double *mhz) {
	CFTypeRef v = IORegistryEntryCreateCFProperty(pmgr, key, NULL, 0);
	if (!v) return 0;
	int n = 0;
	if (CFGetTypeID(v) == CFDataGetTypeID()) {
		CFIndex len = CFDataGetLength(v);
		for (CFIndex off = 0; off + 8 <= len && n < FM_MAX_STEPS; off += 8) {
			uint32_t f;
			memcpy(&f, CFDataGetBytePtr(v) + off, 4);
			if (f) mhz[n++] = f >= 100000000 ? f / 1e6 : f / 1e3;
		}
	}
	CFRelease(v);
	return n;
}

static void fm_freq_close(fm_freq *f) {
	if (f->last) CFRelease(f->last);
	if (f->channels) CFRelease(f->channels);
	if (f->subscription) CFRelease(f->subscription);
	free(f);
}

static fm_freq *fm_freq_open(void) {
	if (!fm_ior_load()) return NULL;
	fm_freq *f = calloc(1, sizeof *f);
	io_registry_entry_t pmgr = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/arm-io/pmgr");
	if (pmgr) {
		f->steps[0] = fm_freq_table(pmgr, CFSTR("voltage-states1-sram"), f->mhz[0]);
		f->steps[1] = fm_freq_table(pmgr, CFSTR("voltage-states5-sram"), f->mhz[1]);
		IOObjectRelease(pmgr);
	}
	CFMutableDictionaryRef wanted = NULL;
	if (f->steps[0] && f->steps[1])
		wanted = fm_ior.copyChannels(CFSTR("CPU Stats"), CFSTR("CPU Core Performance States"), 0, 0, 0);
	if (wanted) {
		f->subscription = fm_ior.subscribe(NULL, wanted, &f->channels, 0, NULL);
		CFRelease(wanted);
	}
	if (!f->subscription || !f->channels) {
		fm_freq_close(f);
		return NULL;
	}
	return f;
}

static double fm_freq_read(fm_freq *f) {
	CFDictionaryRef now = fm_ior.sample(f->subscription, f->channels, NULL);
	if (!now) return 0;
	CFDictionaryRef diff = f->last ? fm_ior.delta(f->last, now, NULL) : NULL;
	if (f->last) CFRelease(f->last);
	f->last = now;
	if (!diff) return 0;
	double weighted = 0, active = 0;
	CFArrayRef list = CFDictionaryGetValue(diff, CFSTR("IOReportChannels"));
	for (CFIndex i = 0; list && i < CFArrayGetCount(list); i++) {
		CFDictionaryRef ch = CFArrayGetValueAtIndex(list, i);
		CFStringRef name = fm_ior.channelName(ch);
		int kind = !name ? -1 : CFStringHasPrefix(name, CFSTR("ECPU")) ? 0 : CFStringHasPrefix(name, CFSTR("PCPU")) ? 1 : -1;
		if (kind < 0) continue;
		int states = fm_ior.stateCount(ch), step = 0;
		double w = 0, a = 0;
		for (int j = 0; j < states; j++) {
			CFStringRef state = fm_ior.stateName(ch, j);
			if (!state || !CFStringHasPrefix(state, CFSTR("V"))) continue;
			double t = fm_ior.residency(ch, j);
			if (step < f->steps[kind] && t > 0) {
				w += t * f->mhz[kind][step];
				a += t;
			}
			step++;
		}
		if (step != f->steps[kind]) {
			active = 0;
			break;
		}
		weighted += w;
		active += a;
	}
	CFRelease(diff);
	return active > 0 ? weighted / active : 0;
}

typedef struct { int32_t pid; int32_t known; uint64_t ns, rss; } fm_proc;

static int fm_procs(fm_proc *out, int max) {
	static mach_timebase_info_data_t tb;
	if (!tb.denom) mach_timebase_info(&tb);
	pid_t *pids = malloc(max * sizeof *pids);
	if (!pids) return -1;
	int n = proc_listallpids(pids, max * (int)sizeof *pids);
	for (int i = 0; i < n; i++) {
		struct proc_taskinfo t;
		out[i] = (fm_proc){.pid = pids[i]};
		if (proc_pidinfo(pids[i], PROC_PIDTASKINFO, 0, &t, sizeof t) != sizeof t) continue;
		out[i].known = 1;
		out[i].ns = (uint64_t)((double)(t.pti_total_user + t.pti_total_system) * tb.numer / tb.denom);
		out[i].rss = t.pti_resident_size;
	}
	free(pids);
	return n;
}

static int fm_proc_who(int pid, char *name, char *path, int size, uint32_t *uid) {
	struct proc_bsdshortinfo b;
	name[0] = path[0] = 0;
	if (proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &b, sizeof b) != sizeof b) return 0;
	strlcpy(name, b.pbsi_comm, sizeof b.pbsi_comm);
	*uid = b.pbsi_uid;
	if (proc_pidpath(pid, path, size) <= 0) path[0] = 0;
	return 1;
}
*/
import "C"

import (
	"bytes"
	"context"
	"math"
	"os/exec"
	"os/user"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

type procCount struct {
	pid int
	cpu time.Duration
	rss uint64
}

type detailState struct {
	smc     C.io_connect_t
	hid     *C.fm_hid
	gpu     C.io_service_t
	freq    *C.fm_freq
	procsAt time.Time
	procs   map[int]time.Duration
}

var smcKeys []C.fm_smc_key

func openDetail() *detailState {
	d := &detailState{smc: C.fm_smc_open(), hid: C.fm_hid_open(), gpu: C.fm_gpu_open(), freq: C.fm_freq_open()}
	if d.smc != 0 && smcKeys == nil {
		var buf [128]C.fm_smc_key
		n := C.fm_smc_find(d.smc, &buf[0], C.int(len(buf)))
		smcKeys = append([]C.fm_smc_key{}, buf[:n]...)
	}
	return d
}

// powerSensors is what the history log keeps open.
type powerSensors struct {
	smc C.io_connect_t
	gpu detailState // only its GPU service
}

func openPowerSensors() powerSensors {
	return powerSensors{smc: C.fm_smc_open(), gpu: detailState{gpu: C.fm_gpu_open()}}
}

// systemWatts reads PSTR, the power the whole Mac draws, on battery or not.
func (p *powerSensors) systemWatts() (float64, bool) {
	key := C.uint32_t('P'<<24 | 'S'<<16 | 'T'<<8 | 'R')
	var v C.float
	if p.smc == 0 || C.fm_smc_float(p.smc, key, &v) == 0 {
		return 0, false
	}
	return float64(v), v > 0 && v < 500
}

func (p *powerSensors) gpuUtil() *float64 {
	if g := p.gpu.readGPU(); g != nil {
		return &g.Util
	}
	return nil
}

func (c *darwinCollector) closeDetail() {
	d := c.detail
	if d == nil {
		return
	}
	c.detail = nil
	if d.smc != 0 {
		C.IOServiceClose(d.smc)
	}
	if d.gpu != 0 {
		C.IOObjectRelease(d.gpu)
	}
	if d.freq != nil {
		C.fm_freq_close(d.freq)
	}
	C.fm_hid_close(d.hid)
}

func (c *darwinCollector) readDetail(s *Sample) {
	if c.detail == nil {
		c.detail = openDetail()
	}
	d := c.detail
	if d.freq != nil {
		s.CPU.FreqMHz = math.Round(float64(C.fm_freq_read(d.freq)))
	}
	groups := d.readTemps()
	add := func(label string, v float64, g C.fm_group) {
		if g.count > 0 {
			s.Temps = append(s.Temps, Temp{Label: label, C: round1(v)})
		}
	}
	mean := func(g C.fm_group) float64 { return float64(g.sum) / float64(max(g.count, 1)) }
	cpu, gpu := groups[C.FM_CPU], groups[C.FM_GPU]
	add("CPU", mean(cpu), cpu)
	add("CPU peak", float64(cpu.peak), cpu)
	add("GPU", mean(gpu), gpu)
	add("SSD", float64(groups[C.FM_SSD].peak), groups[C.FM_SSD])
	add("Battery", mean(groups[C.FM_BATTERY]), groups[C.FM_BATTERY])
	s.Fans = d.readFans()
	if g := d.readGPU(); g != nil {
		if gpu.count > 0 {
			t := round1(mean(gpu))
			g.TempC = &t
		}
		s.GPUs = []GPU{*g}
	}
	s.Procs = c.readProcs()
}

func (d *detailState) readTemps() [C.FM_GROUPS]C.fm_group {
	var groups [C.FM_GROUPS]C.fm_group
	C.fm_hid_read(d.hid, &groups[0])
	if d.smc != 0 && len(smcKeys) > 0 {
		C.fm_smc_temps(d.smc, &smcKeys[0], C.int(len(smcKeys)), &groups[0])
	}
	return groups
}

func (d *detailState) readFans() []Fan {
	if d.smc == 0 {
		return nil
	}
	var rpm [10]C.float
	n := int(C.fm_smc_fans(d.smc, &rpm[0], C.int(len(rpm))))
	var fans []Fan
	for i := range n {
		fans = append(fans, Fan{Label: "Fan " + strconv.Itoa(i+1), RPM: math.Round(float64(rpm[i]))})
	}
	return fans
}

func (d *detailState) readGPU() *GPU {
	if d.gpu == 0 {
		return nil
	}
	var name [128]C.char
	var util, mem C.int64_t
	if C.fm_gpu_read(d.gpu, &name[0], C.int(len(name)), &util, &mem) == 0 {
		return nil
	}
	return &GPU{Name: C.GoString(&name[0]) + " GPU", Util: float64(util), MemUsed: uint64(max(mem, 0)), Unified: true}
}

func (c *darwinCollector) readProcs() *ProcList {
	d := c.detail
	size := int(C.proc_listallpids(nil, 0)) + 64
	buf := make([]C.fm_proc, size)
	n := int(C.fm_procs(&buf[0], C.int(size)))
	if n <= 0 {
		return nil
	}
	now := time.Now()
	list := make([]procCount, 0, n)
	cur := make(map[int]time.Duration, n)
	var foreign []string
	for _, p := range buf[:n] {
		cur[int(p.pid)] = cpuUnknown
		if p.known != 0 {
			list = append(list, procCount{pid: int(p.pid), cpu: time.Duration(p.ns), rss: uint64(p.rss)})
		} else if p.pid > 0 {
			foreign = append(foreign, strconv.Itoa(int(p.pid)))
		}
	}
	list = append(list, readForeign(foreign)...)

	secs := now.Sub(d.procsAt).Seconds()
	procs := make([]Proc, len(list))
	for i, p := range list {
		cur[p.pid] = p.cpu
		procs[i] = Proc{PID: p.pid, Mem: p.rss}
		if d.procs != nil {
			procs[i].CPU = round1(100 * cpuUsed(d.procs, p.pid, p.cpu).Seconds() / secs)
		}
	}
	d.procs, d.procsAt = cur, now

	out := &ProcList{Total: n, Top: []Proc{}}
	for _, p := range pickTop(procs) {
		var ok bool
		if p.Name, p.User, ok = c.identify(p.PID); ok {
			out.Top = append(out.Top, p)
		}
	}
	return out
}

const cpuUnknown time.Duration = -1

func cpuUsed(prev map[int]time.Duration, pid int, cpu time.Duration) time.Duration {
	last := prev[pid]
	switch {
	case last == cpuUnknown:
		return 0
	case last > cpu:
		return cpu
	}
	return cpu - last
}

func readForeign(pids []string) []procCount {
	if len(pids) == 0 {
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "/bin/ps", "-o", "pid=,time=,rss=", "-p", strings.Join(pids, ","))
	cmd.Env = []string{"LC_ALL=C"}
	text, _ := cmd.Output()
	list := make([]procCount, 0, len(pids))
	for line := range bytes.Lines(text) {
		f := strings.Fields(string(line))
		if len(f) != 3 {
			continue
		}
		pid, err1 := strconv.Atoi(f[0])
		cpu, ok := parseCPUTime(f[1])
		kb, err2 := strconv.ParseUint(f[2], 10, 64)
		if err1 == nil && err2 == nil && ok {
			list = append(list, procCount{pid: pid, cpu: cpu, rss: kb << 10})
		}
	}
	return list
}

func parseCPUTime(s string) (time.Duration, bool) {
	days, rest, hasDays := strings.Cut(s, "-")
	total := 0.0
	if hasDays {
		n, err := strconv.Atoi(days)
		if err != nil {
			return 0, false
		}
		total = float64(n) * 24
	} else {
		rest = s
	}
	for i, part := range strings.Split(rest, ":") {
		v, err := strconv.ParseFloat(part, 64)
		if err != nil {
			return 0, false
		}
		if i > 0 {
			total *= 60
		}
		total += v
	}
	return time.Duration(total * float64(time.Second)), true
}

func (c *darwinCollector) identify(pid int) (name, owner string, ok bool) {
	var short [32]C.char
	var path [C.PROC_PIDPATHINFO_MAXSIZE]C.char
	var uid C.uint32_t
	if C.fm_proc_who(C.int(pid), &short[0], &path[0], C.int(len(path)), &uid) == 0 {
		return "", "", false
	}
	return procName(C.GoString(&short[0]), C.GoString(&path[0])), c.userName(uint32(uid)), true
}

func procName(short, path string) string {
	if path == "" {
		return short
	}
	dir, base := filepath.Split(path)
	dir = filepath.Clean(dir)
	if filepath.Base(dir) == "versions" {
		return filepath.Base(filepath.Dir(dir))
	}
	return base
}

func (c *darwinCollector) userName(uid uint32) string {
	if name, ok := c.users[uid]; ok {
		return name
	}
	id := strconv.FormatUint(uint64(uid), 10)
	name := id
	if u, err := user.LookupId(id); err == nil {
		name = u.Username
	}
	c.users[uid] = name
	return name
}
