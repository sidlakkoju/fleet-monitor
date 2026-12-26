#include "LocalReadings.h"
#include <IOKit/IOBSD.h>
#include <IOKit/storage/IOBlockStorageDriver.h>
#include <IOKit/storage/IOMedia.h>
#include <IOKit/storage/IOStorageProtocolCharacteristics.h>
#include <SystemConfiguration/SystemConfiguration.h>
#include <mach/mach.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>

static mach_port_t fm_host(void) {
	static mach_port_t host;
	if (!host) host = mach_host_self();
	return host;
}

int fm_cores(fm_core *out, int max) {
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

int fm_memory(fm_mem *m) {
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

int fm_interfaces(fm_if *out, int max) {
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

int fm_device_is_image(const char *bsd) {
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

int fm_disk_io(fm_io *out, int max) {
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

int fm_battery(fm_batt *b) {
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

void fm_hostname(char *out, int size) {
	out[0] = 0;
	CFStringRef name = SCDynamicStoreCopyLocalHostName(NULL);
	if (!name) return;
	CFStringGetCString(name, out, size, kCFStringEncodingUTF8);
	CFRelease(name);
}
io_service_t fm_gpu_open(void) {
	return IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"));
}

int fm_gpu_read(io_service_t s, char *name, int size, int64_t *util, int64_t *mem) {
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
