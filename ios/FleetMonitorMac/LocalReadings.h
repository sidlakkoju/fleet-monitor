#ifndef LOCAL_READINGS_H
#define LOCAL_READINGS_H

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <stdint.h>

typedef struct { uint32_t busy, total; } fm_core;
typedef struct { uint64_t total, app, wired, compressed, cached, swapTotal, swapUsed; } fm_mem;
typedef struct { char name[32]; uint64_t rx, tx; } fm_if;
typedef struct { char name[32]; uint64_t id, read, write; } fm_io;
typedef struct {
	int64_t installed, external, charging, full, percent, minutes, cycles, health10, milliwatts, hasPower;
} fm_batt;

int fm_cores(fm_core *out, int max);
int fm_memory(fm_mem *m);
int fm_interfaces(fm_if *out, int max);
int fm_disk_io(fm_io *out, int max);
int fm_battery(fm_batt *b);
int fm_device_is_image(const char *bsd);
io_service_t fm_gpu_open(void);
int fm_gpu_read(io_service_t s, char *name, int size, int64_t *util, int64_t *mem);
void fm_hostname(char *out, int size);

#endif
