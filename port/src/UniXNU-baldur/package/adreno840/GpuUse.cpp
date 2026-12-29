// SPDX-License-Identifier: BSD-2-Clause-Patent
// debug.baldur_gpu_programs, debug.baldur_gpu_long, and what Activity Monitor reads from the registry, see GpuUse.h.
#include <IOKit/IOLib.h>
#include <IOKit/IORegistryEntry.h>
#include <libkern/c++/OSArray.h>
#include <libkern/c++/OSDictionary.h>
#include <libkern/c++/OSNumber.h>
#include <libkern/c++/OSString.h>
#include <kern/clock.h>
#include <sys/sysctl.h>
#include "GpuUse.h"

extern "C" void proc_name(int pid, char *name, int bytes);
extern "C" volatile uint64_t native_adreno_long_jobs[8][8], native_adreno_slow_jobs[16][8];     // NativeAdrenoSubmit.cpp

namespace {

baldur_gpu_use::Table gUse;
baldur_gpu_use::Load gLoad;
IOLock *gLoadLock;
struct sysctl_oid gUseOid, gLongOid;

uint64_t now()                      // us
{
    uint64_t ns = 0;
    absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
    return ns / 1000;
}

void set(OSDictionary *to, const char *key, uint64_t value)
{
    if (OSNumber *number = OSNumber::withNumber(value, 64)) {
        to->setObject(key, number);
        number->release();
    }
}

int useSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    char text[1800];
    const size_t length = gUse.text(text, sizeof text, now(), snprintf);
    return SYSCTL_OUT(request, text, length + 1);
}

// Read without the driver's lock: a row that is just being written gives one odd line.
int longSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    char text[2400];
    size_t length = baldur_gpu_use::long_text(text, sizeof text, "longest", native_adreno_long_jobs, 8, true, snprintf, proc_name);
    length += baldur_gpu_use::long_text(text + length, sizeof text - length, "newest over 8 ms", native_adreno_slow_jobs, 16, false, snprintf, proc_name);
    return SYSCTL_OUT(request, text, length + 1);
}

void offer(struct sysctl_oid &oid, const char *name, int (*handler)(struct sysctl_oid *, void *, int, struct sysctl_req *), const char *about)
{
    oid.oid_parent = &sysctl__debug_children;
    oid.oid_number = OID_AUTO;
    oid.oid_kind = CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_OID2;
    oid.oid_name = name;
    oid.oid_handler = handler;
    oid.oid_fmt = "A";
    oid.oid_descr = about;
    oid.oid_version = SYSCTL_OID_VERSION;
    sysctl_register_oid(&oid);
}

}  // namespace

// Each finished job, from NativeAdrenoSubmit::noteJobTime (scripts/baldur_adreno_submit.py), with the driver's lock held.
extern "C" void baldur_gpu_use_note(int32_t pid, uint64_t us) { gUse.note(pid, us, now(), proc_name); }

// The registry's two places Apple's driver has, filled when they are read (scripts/build-baldur-adreno840.py puts the calls in). The accelerator says how busy
// the GPU is. There is one number: this GPU's clock counts vertices and pixels together.
extern "C" void baldur_gpu_use_tell(IORegistryEntry *accelerator)
{
    OSDictionary *const all = OSDictionary::withCapacity(3);
    if (all && gLoadLock) {
        IOLockLock(gLoadLock);
        const uint32_t percent = gLoad.percent(now(), __atomic_load_n(&gUse.busy_us, __ATOMIC_RELAXED));
        IOLockUnlock(gLoadLock);
        static const char *const keys[] = {"Device Utilization %", "Renderer Utilization %", "Tiler Utilization %"};
        for (const char *key : keys) set(all, key, percent);
        accelerator->setProperty("PerformanceStatistics", all);
    }
    if (all) all->release();
}

// A program's connection tells its time, in ns: Activity Monitor's columns "% GPU" and "GPU Time". An empty list from every other connection of the program.
extern "C" void baldur_gpu_use_tell_program(IORegistryEntry *connection, int32_t pid)
{
    OSArray *const list = OSArray::withCapacity(1);
    if (!list) return;
    if (const baldur_gpu_use::Row *const row = gUse.told(pid, connection)) {
        if (OSDictionary *const use = OSDictionary::withCapacity(3)) {
            set(use, "accumulatedGPUTime", row->us * 1000);
            set(use, "lastSubmittedTime", row->last_us * 1000);
            if (OSString *const metal = OSString::withCString("Metal")) use->setObject("API", metal), metal->release();
            list->setObject(use);
            use->release();
        }
    }
    connection->setProperty("AppUsage", list);
    list->release();
}
extern "C" void baldur_gpu_use_forget(const void *connection, int32_t pid) { gUse.forget(pid, connection); }

void baldur_gpu_use_start()
{
    gLoadLock = IOLockAlloc();
    offer(gUseOid, "baldur_gpu_programs", useSysctl, "The GPU's time by program since the start (package/adreno840/GpuUse.h)");
    offer(gLongOid, "baldur_gpu_long", longSysctl, "The jobs that held the GPU longest (package/adreno840/GpuUse.h)");
}
