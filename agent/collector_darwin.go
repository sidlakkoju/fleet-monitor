package main

/*
#cgo LDFLAGS: -framework IOKit -framework CoreFoundation -framework SystemConfiguration
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOBSD.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/IOBlockStorageDriver.h>
#include <IOKit/storage/IOMedia.h>
#include <IOKit/storage/IOStorageProtocolCharacteristics.h>
#include <SystemConfiguration/SystemConfiguration.h>
#include <mach/mach.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/sysctl.h>

typedef struct { uint32_t busy, total; } fm_core;
typedef struct { uint64_t total, app, wired, compressed, cached, swapTotal, swapUsed; } fm_mem;
typedef struct { char name[32]; uint64_t rx, tx; } fm_if;
typedef struct { char name[32]; uint64_t id, read, write; } fm_io;
typedef struct {
	int64_t installed, external, charging, full, percent, minutes, cycles, health10, milliwatts, hasPower;
} fm_batt;

static mach_port_t fm_host(void) {
	static mach_port_t host;
	if (!host) host = mach_host_self();
	return host;
}

static int fm_cores(fm_core *out, int max) {
	natural_t n = 0;
	processor_info_array_t info = NULL;
	mach_msg_type_number_t count = 0;
	if (host_processor_info(fm_host(), PROCESSOR_CPU_LOAD_INFO, &n, &info, &count) != KERN_SUCCESS) return -1;
	int cores = (int)n < max ? (int)n : max;
	processor_cpu_load_info_t load = (processor_cpu_load_info_t)info;
	for (int i = 0; i < cores; i++) {
		unsigned int *t = load[i].cpu_ticks;
		out[i].busy = t[CPU_STATE_USER] + t[CPU_STATE_SYSTEM] + t[CPU_STATE_NICE];
		out[i].total = out[i].busy + t[CPU_STATE_IDLE];
	}
	vm_deallocate(mach_task_self(), (vm_address_t)info, count * sizeof(integer_t));
	return cores;
}

static int fm_memory(fm_mem *m) {
	size_t len = sizeof m->total;
	if (sysctlbyname("hw.memsize", &m->total, &len, NULL, 0)) return -1;
	vm_statistics64_data_t vm;
	mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
	if (host_statistics64(fm_host(), HOST_VM_INFO64, (host_info64_t)&vm, &count) != KERN_SUCCESS) return -1;
	uint64_t page = vm_kernel_page_size;
	m->app = vm.internal_page_count > vm.purgeable_count ? (vm.internal_page_count - vm.purgeable_count) * page : 0;
	m->wired = vm.wire_count * page;
	m->compressed = vm.compressor_page_count * page;
	m->cached = ((uint64_t)vm.external_page_count + vm.purgeable_count) * page;
	struct xsw_usage swap;
	len = sizeof swap;
	if (sysctlbyname("vm.swapusage", &swap, &len, NULL, 0) == 0) {
		m->swapTotal = swap.xsu_total;
		m->swapUsed = swap.xsu_used;
	}
	return 0;
}

static int fm_interfaces(fm_if *out, int max) {
	int count = 0;
	size_t len = sizeof count;
	int system[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT};
	if (sysctl(system, 5, &count, &len, NULL, 0)) return -1;
	int n = 0;
	for (int i = 1; i <= count && n < max; i++) {
		int row[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, i, IFDATA_GENERAL};
		struct ifmibdata d;
		len = sizeof d;
		if (sysctl(row, 6, &d, &len, NULL, 0)) continue;
		memset(&out[n], 0, sizeof out[n]);
		strlcpy(out[n].name, d.ifmd_name, sizeof out[n].name);
		out[n].rx = d.ifmd_data.ifi_ibytes;
		out[n].tx = d.ifmd_data.ifi_obytes;
		n++;
	}
	return n;
}

static int64_t fm_number(CFTypeRef v, int64_t missing) {
	int64_t out = missing;
	if (!v) return missing;
	if (CFGetTypeID(v) == CFBooleanGetTypeID()) return CFBooleanGetValue(v);
	if (CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue(v, kCFNumberSInt64Type, &out);
	return out;
}

static int64_t fm_property(io_registry_entry_t e, CFStringRef key, int64_t missing) {
	CFTypeRef v = IORegistryEntryCreateCFProperty(e, key, kCFAllocatorDefault, 0);
	int64_t out = fm_number(v, missing);
	if (v) CFRelease(v);
	return out;
}

static int64_t fm_member(CFDictionaryRef d, CFStringRef key, int64_t missing) {
	return d ? fm_number(CFDictionaryGetValue(d, key), missing) : missing;
}

static int fm_is_image(io_registry_entry_t e) {
	CFTypeRef v = IORegistryEntrySearchCFProperty(e, kIOServicePlane, CFSTR(kIOPropertyProtocolCharacteristicsKey),
		kCFAllocatorDefault, kIORegistryIterateRecursively | kIORegistryIterateParents);
	if (!v) return 0;
	int image = 0;
	if (CFGetTypeID(v) == CFDictionaryGetTypeID()) {
		CFTypeRef kind = CFDictionaryGetValue(v, CFSTR(kIOPropertyPhysicalInterconnectTypeKey));
		image = kind && CFEqual(kind, CFSTR(kIOPropertyPhysicalInterconnectTypeVirtual));
	}
	CFRelease(v);
	return image;
}

static int fm_device_is_image(const char *bsd) {
	io_service_t e = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, bsd));
	if (!e) return 0;
	int image = fm_is_image(e);
	IOObjectRelease(e);
	return image;
}

static void fm_media_name(io_registry_entry_t driver, char *out, int size) {
	io_registry_entry_t media = 0;
	out[0] = 0;
	if (IORegistryEntryGetChildEntry(driver, kIOServicePlane, &media) != KERN_SUCCESS) return;
	CFTypeRef v = IORegistryEntryCreateCFProperty(media, CFSTR(kIOBSDNameKey), kCFAllocatorDefault, 0);
	if (v) {
		if (CFGetTypeID(v) == CFStringGetTypeID()) CFStringGetCString(v, out, size, kCFStringEncodingUTF8);
		CFRelease(v);
	}
	IOObjectRelease(media);
}

static int fm_disk_io(fm_io *out, int max) {
	io_iterator_t it = 0;
	if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOBlockStorageDriverClass), &it) != KERN_SUCCESS) return -1;
	int n = 0;
	for (io_service_t s; (s = IOIteratorNext(it)); IOObjectRelease(s)) {
		if (n >= max || fm_is_image(s)) continue;
		fm_io *o = &out[n];
		fm_media_name(s, o->name, sizeof o->name);
		if (!o->name[0]) continue;
		CFTypeRef stats = IORegistryEntryCreateCFProperty(s, CFSTR(kIOBlockStorageDriverStatisticsKey), kCFAllocatorDefault, 0);
		if (!stats) continue;
		if (CFGetTypeID(stats) == CFDictionaryGetTypeID()) {
			IORegistryEntryGetRegistryEntryID(s, &o->id);
			o->read = fm_member(stats, CFSTR(kIOBlockStorageDriverStatisticsBytesReadKey), 0);
			o->write = fm_member(stats, CFSTR(kIOBlockStorageDriverStatisticsBytesWrittenKey), 0);
			n++;
		}
		CFRelease(stats);
	}
	IOObjectRelease(it);
	return n;
}

static int fm_battery(fm_batt *b) {
	io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"));
	if (!s) return -1;
	b->installed = fm_property(s, CFSTR("BatteryInstalled"), 0);
	b->external = fm_property(s, CFSTR("ExternalConnected"), 0);
	b->charging = fm_property(s, CFSTR("IsCharging"), 0);
	b->full = fm_property(s, CFSTR("FullyCharged"), 0);
	b->minutes = fm_property(s, CFSTR("TimeRemaining"), -1);
	b->cycles = fm_property(s, CFSTR("CycleCount"), -1);
	int64_t now = fm_property(s, CFSTR("CurrentCapacity"), -1), max = fm_property(s, CFSTR("MaxCapacity"), 0);
	b->percent = now >= 0 && max > 0 ? now * 100 / max : -1;
	int64_t none = INT64_MIN;
	int64_t ma = fm_property(s, CFSTR("Amperage"), none), mv = fm_property(s, CFSTR("Voltage"), none);
	b->hasPower = ma != none && mv != none;
	b->milliwatts = b->hasPower ? -ma * mv / 1000 : 0;
	b->health10 = -1;
	CFTypeRef data = IORegistryEntryCreateCFProperty(s, CFSTR("BatteryData"), kCFAllocatorDefault, 0);
	if (data) {
		if (CFGetTypeID(data) == CFDictionaryGetTypeID()) {
			int64_t design = fm_member(data, CFSTR("DesignCapacity"), 0);
			int64_t nominal = fm_member(data, CFSTR("NominalChargeCapacity"), 0);
			if (design > 0 && nominal > 0) b->health10 = (nominal * 1000 + design / 2) / design;
		}
		CFRelease(data);
	}
	IOObjectRelease(s);
	return 0;
}

static void fm_hostname(char *out, int size) {
	out[0] = 0;
	CFStringRef name = SCDynamicStoreCopyLocalHostName(NULL);
	if (!name) return;
	CFStringGetCString(name, out, size, kCFStringEncodingUTF8);
	CFRelease(name);
}
*/
import "C"

import (
	"errors"
	"os"
	"sort"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

type ioCount struct{ in, out uint64 }

type ioWindow[K comparable] struct {
	at   time.Time
	last map[K]ioCount
}

func (w *ioWindow[K]) rates(now time.Time, cur map[K]ioCount) func(K) (float64, float64) {
	last, secs := w.last, now.Sub(w.at).Seconds()
	w.at, w.last = now, cur
	return func(k K) (float64, float64) {
		p, ok := last[k]
		if !ok || secs <= 0 {
			return 0, 0
		}
		return perSecond(cur[k].in, p.in, secs), perSecond(cur[k].out, p.out, secs)
	}
}

func perSecond(cur, prev uint64, secs float64) float64 {
	if cur < prev {
		return 0
	}
	return float64(cur-prev) / secs
}

type darwinCollector struct {
	host   Host
	boot   time.Time
	cores  []C.fm_core
	net    ioWindow[string]
	disk   ioWindow[uint64]
	images map[string]bool
	detail *detailState
	users  map[uint32]string
}

func NewCollector() (Collector, error) {
	var boot syscall.Timeval
	size := C.size_t(unsafe.Sizeof(boot))
	name := C.CString("kern.boottime")
	defer C.free(unsafe.Pointer(name))
	if C.sysctlbyname(name, unsafe.Pointer(&boot), &size, nil, 0) != 0 {
		return nil, errors.New("cannot read the boot time")
	}
	c := &darwinCollector{boot: time.Unix(boot.Unix()), users: map[uint32]string{}}
	c.host = Host{Name: hostName(), OS: "darwin", OSName: "macOS", Agent: version}
	if v, err := syscall.Sysctl("kern.osproductversion"); err == nil {
		c.host.OSName += " " + v
	}
	c.host.Kernel, _ = syscall.Sysctl("kern.osrelease")
	c.host.CPUModel, _ = syscall.Sysctl("machdep.cpu.brand_string")
	return c, nil
}

func hostName() string {
	var buf [256]C.char
	C.fm_hostname(&buf[0], C.int(len(buf)))
	if s := C.GoString(&buf[0]); s != "" {
		return s
	}
	s, _ := os.Hostname()
	return strings.TrimSuffix(s, ".local")
}

func (c *darwinCollector) Release() {
	c.cores, c.images = nil, nil
	c.net, c.disk = ioWindow[string]{}, ioWindow[uint64]{}
	c.closeDetail()
}

func (c *darwinCollector) Collect(detail bool) (*Sample, error) {
	now := time.Now()
	s := &Sample{V: 1, TS: now.UnixMilli(), Detail: detail, Host: c.host}
	s.Host.Uptime = int64(now.Sub(c.boot).Seconds())
	if err := c.readCPU(&s.CPU); err != nil {
		return nil, err
	}
	if err := readMem(&s.Mem); err != nil {
		return nil, err
	}
	s.Disks = c.readDisks()
	s.DiskIO = c.readDiskIO()
	s.Net = c.readNet()
	s.Batt = readBattery()
	if detail {
		c.readDetail(s)
	} else {
		c.closeDetail()
	}
	return s, nil
}

func (c *darwinCollector) readCPU(out *CPU) error {
	var buf [256]C.fm_core
	n := int(C.fm_cores(&buf[0], C.int(len(buf))))
	if n <= 0 {
		return errors.New("host_processor_info failed")
	}
	out.Cores = make([]float64, n)
	if len(c.cores) == n {
		var busy, total uint64
		for i := range n {
			b, t := uint32(buf[i].busy-c.cores[i].busy), uint32(buf[i].total-c.cores[i].total)
			if t > 0 {
				out.Cores[i] = min(100, 100*float64(b)/float64(t))
			}
			busy, total = busy+uint64(b), total+uint64(t)
		}
		if total > 0 {
			out.Total = min(100, 100*float64(busy)/float64(total))
		}
	}
	c.cores = append(c.cores[:0], buf[:n]...)
	var load [3]C.double
	if C.getloadavg(&load[0], 3) == 3 {
		out.Load = [3]float64{float64(load[0]), float64(load[1]), float64(load[2])}
	}
	return nil
}

func readMem(out *Mem) error {
	var m C.fm_mem
	if C.fm_memory(&m) != 0 {
		return errors.New("cannot read memory statistics")
	}
	out.Total = uint64(m.total)
	out.Used = min(uint64(m.app+m.wired+m.compressed), out.Total)
	out.Available = out.Total - out.Used
	out.Cached = uint64(m.cached)
	out.SwapTotal, out.SwapUsed = uint64(m.swapTotal), uint64(m.swapUsed)
	return nil
}

func (c *darwinCollector) readDisks() []Disk {
	disks := []Disk{}
	n, err := syscall.Getfsstat(nil, C.MNT_NOWAIT)
	if err != nil {
		return disks
	}
	mounts := make([]syscall.Statfs_t, n+8)
	if n, err = syscall.Getfsstat(mounts, C.MNT_NOWAIT); err != nil {
		return disks
	}
	images := map[string]bool{}
	for _, m := range mounts[:n] {
		mount, device := cString(m.Mntonname[:]), cString(m.Mntfromname[:])
		root := mount == "/"
		bsd, isDevice := strings.CutPrefix(device, "/dev/")
		if !isDevice || m.Flags&C.MNT_LOCAL == 0 || m.Blocks == 0 {
			continue
		}
		if !root {
			if m.Flags&C.MNT_DONTBROWSE != 0 {
				continue
			}
			key := device + " " + mount
			image, known := c.images[key]
			if !known {
				image = deviceIsImage(bsd)
			}
			images[key] = image
			if image {
				continue
			}
		}
		if fresh := (syscall.Statfs_t{}); syscall.Statfs(mount, &fresh) == nil {
			m = fresh
		}
		block := uint64(m.Bsize)
		disks = append(disks, Disk{
			Mount: mount, Device: device, FS: cString(m.Fstypename[:]),
			Total: m.Blocks * block, Used: (m.Blocks - m.Bfree) * block, Free: m.Bavail * block,
		})
	}
	c.images = images
	return disks
}

func deviceIsImage(bsd string) bool {
	name := C.CString(bsd)
	defer C.free(unsafe.Pointer(name))
	return C.fm_device_is_image(name) != 0
}

func cString(b []int8) string {
	return C.GoString((*C.char)(unsafe.Pointer(&b[0])))
}

func (c *darwinCollector) readDiskIO() []DiskIO {
	list := []DiskIO{}
	var buf [64]C.fm_io
	n := int(C.fm_disk_io(&buf[0], C.int(len(buf))))
	if n < 0 {
		return list
	}
	cur := make(map[uint64]ioCount, n)
	for _, d := range buf[:n] {
		cur[uint64(d.id)] = ioCount{uint64(d.read), uint64(d.write)}
	}
	rate := c.disk.rates(time.Now(), cur)
	for i := range buf[:n] {
		r, w := rate(uint64(buf[i].id))
		list = append(list, DiskIO{Device: C.GoString(&buf[i].name[0]), Read: r, Write: w})
	}
	sort.Slice(list, func(i, j int) bool { return list[i].Device < list[j].Device })
	return list
}

func (c *darwinCollector) readNet() []NetIf {
	list := []NetIf{}
	var buf [256]C.fm_if
	n := int(C.fm_interfaces(&buf[0], C.int(len(buf))))
	if n < 0 {
		return list
	}
	cur := make(map[string]ioCount, n)
	for i := range buf[:n] {
		cur[C.GoString(&buf[i].name[0])] = ioCount{uint64(buf[i].rx), uint64(buf[i].tx)}
	}
	rate := c.net.rates(time.Now(), cur)
	for i := range buf[:n] {
		name := C.GoString(&buf[i].name[0])
		total := cur[name]
		if strings.HasPrefix(name, "lo") || total.in+total.out == 0 {
			continue
		}
		rx, tx := rate(name)
		list = append(list, NetIf{Name: name, RX: rx, TX: tx, RXTotal: total.in, TXTotal: total.out, Virtual: isVirtual(name)})
	}
	return list
}

func isVirtual(name string) bool {
	n, ok := strings.CutPrefix(name, "en")
	return !ok || n == "" || strings.Trim(n, "0123456789") != ""
}

func readBattery() *Battery {
	var b C.fm_batt
	if C.fm_battery(&b) != 0 || b.installed == 0 || b.percent < 0 {
		return nil
	}
	out := &Battery{Percent: float64(b.percent)}
	switch {
	case b.external == 0:
		out.State = "discharging"
	case b.full != 0:
		out.State = "full"
	case b.charging != 0:
		out.State = "charging"
	default:
		out.State = "ac"
	}
	moving := out.State == "discharging" || out.State == "charging"
	if m := int(b.minutes); moving && m > 0 && m < 65535 {
		out.Minutes = &m
	}
	if b.hasPower != 0 {
		w := float64(b.milliwatts) / 1000
		out.Watts = &w
	}
	if n := int(b.cycles); n >= 0 {
		out.Cycles = &n
	}
	if b.health10 > 0 {
		h := float64(b.health10) / 10
		out.HealthPc = &h
	}
	return out
}
