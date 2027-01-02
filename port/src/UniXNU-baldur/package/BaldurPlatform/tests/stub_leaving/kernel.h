// SPDX-License-Identifier: BSD-2-Clause-Patent
// The little of the kernel that BaldurPowerOff.cpp uses, for tests/leaving.cpp: threads and waiting are real, the rest does nothing.
#pragma once
#define thread_t mach_thread_t                              // the kernel's is another one
#include <mach/mach.h>
#include <mach/mach_time.h>
#undef thread_t
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
typedef unsigned long testSize;
typedef int wait_result_t;
typedef pthread_t thread_t;
typedef const volatile void *event_t;
#define THREAD_NULL nullptr
#define THREAD_CONTINUE_NULL nullptr
#ifndef NSEC_PER_MSEC
#define NSEC_PER_MSEC 1000000ull
#endif
enum {THREAD_UNINT = 0};
#define IOLog(...) printf(__VA_ARGS__)
#define mach_absolute_time() clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
static inline void absolutetime_to_nanoseconds(uint64_t t, uint64_t *ns) {*ns = t;}
static inline void IOSleep(unsigned ms) {usleep(ms * 1000);}
static inline void IODelay(unsigned) {}
static inline int kernel_thread_start(void (*)(void *, wait_result_t), void *, thread_t *) {return 1;}
static inline void thread_set_thread_name(thread_t, const char *) {}
static inline void thread_deallocate(thread_t) {}
static inline thread_t current_thread() {return pthread_self();}
#define thread_terminate(t) ((void)(t), 0)

// One thread waits, for one event at a time; a wake-up without a waiter is lost, as in the kernel.
static pthread_mutex_t testLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t testWoken = PTHREAD_COND_INITIALIZER;
static event_t testEvent;
static uint64_t testUntil;
static void (*testBeforeWait)();                            // what happens just before the wait begins
static inline void assert_wait_timeout(event_t event, int, uint32_t n, uint64_t scale)
{
    if (testBeforeWait) testBeforeWait(), testBeforeWait = nullptr;
    pthread_mutex_lock(&testLock);
    testEvent = event, testUntil = mach_absolute_time() + n * scale;
    pthread_mutex_unlock(&testLock);
}
static inline int thread_wakeup(event_t event)
{
    pthread_mutex_lock(&testLock);
    if (testEvent == event) testEvent = nullptr, pthread_cond_broadcast(&testWoken);
    pthread_mutex_unlock(&testLock);
    return 0;
}
static inline int thread_block(void *)
{
    pthread_mutex_lock(&testLock);
    for (uint64_t now; testEvent && (now = mach_absolute_time()) < testUntil;) {
        const timespec t = {time_t((testUntil - now) / 1000000000), long((testUntil - now) % 1000000000)};
        pthread_cond_timedwait_relative_np(&testWoken, &testLock, &t);
    }
    testEvent = nullptr;
    pthread_mutex_unlock(&testLock);
    return 0;
}

typedef uint32_t UInt32;
typedef int IOReturn;
enum {kIOReturnSuccess = 0, kIOMessageSystemPagingOff = 1, kIOMessageSystemWillPowerOff, kIOMessageSystemWillRestart};
enum {kPEHaltCPU, kPERestartCPU, kPEUPSDelayHaltCPU};
enum {kIORegistryIterateRecursively = 1};
#define kIOMapAnywhere 0
#define kIOMapInhibitCache 0
#define OSSafeReleaseNULL(x) do {(x) = nullptr;} while (0)
struct IORegistryPlane;
static const IORegistryPlane *const gIOServicePlane = nullptr;
struct OSObject {void release() {}};
struct OSIterator : OSObject {OSObject *getNextObject() {return nullptr;}};
struct OSMetaClass {const char *getClassName() const {return "";}};
struct IORegistryEntry : OSObject {const char *getName() const {return "";} const OSMetaClass *getMetaClass() const {static OSMetaClass m; return &m;}};
struct IORegistryIterator : OSObject {
    static IORegistryIterator *iterateOver(const IORegistryPlane *, int) {return nullptr;}
    IORegistryEntry *getNextObject() {return nullptr;}
};
struct IONotifier;
struct IOPMrootDomain;
struct IOService : IORegistryEntry {
    static IOService *getPlatform() {return nullptr;}
    static IOPMrootDomain *getPMRootDomain() {return nullptr;}
    uint32_t getBusyState() {return 0;}
    OSIterator *getClientIterator() {return nullptr;}
};
#define OSDynamicCast(type, x) static_cast<type *>(x)
static inline IONotifier *registerPrioritySleepWakeInterest(IOReturn (*)(void *, void *, UInt32, IOService *, void *, testSize), void *) {return nullptr;}
static inline int PE_parse_boot_argn(const char *, void *, int) {return 0;}
extern "C" int (*PE_halt_restart)(unsigned int);
extern "C" int IOPMRootDomainGetWillShutdown(void);
struct IOMemoryMap {uint64_t getVirtualAddress() {return 0;}};
struct IODeviceMemory {
    static IODeviceMemory *withRange(uint64_t, uint64_t) {return nullptr;}
    IOMemoryMap *map(int) {return nullptr;}
};

// What BaldurSwitch.h needs; the test turns the switch itself.
struct sysctl_req {bool newptr; uint32_t value;};
struct sysctl_oid_list {int unused;};
struct sysctl_oid {
    sysctl_oid_list *oid_parent;
    int oid_number, oid_kind;
    const char *oid_name, *oid_fmt, *oid_descr;
    int (*oid_handler)(sysctl_oid *, void *, int, sysctl_req *);
    int oid_version;
};
static sysctl_oid_list sysctl__debug_children;
static sysctl_oid *testSwitch;                              // the last one published
static inline void sysctl_register_oid(sysctl_oid *oid) {testSwitch = oid;}
static inline int sysctl_io_number(sysctl_req *request, uint32_t, size_t, void *value, int *changed)
{
    *changed = request->newptr;
    if (request->newptr) memcpy(value, &request->value, 4);
    return 0;
}
enum {OID_AUTO, CTLTYPE_INT = 0, CTLTYPE_STRING = 0, CTLFLAG_RW = 0, CTLFLAG_RD = 0, CTLFLAG_LOCKED = 0, CTLFLAG_OID2 = 0, CTLFLAG_ANYBODY = 0, SYSCTL_OID_VERSION = 0};
#define kIOClientPrivilegeAdministrator "root"
#define kIOClientPrivilegeConsoleUser "user"
struct IOUserClient {static IOReturn clientHasPrivilege(task_t, const char *) {return kIOReturnSuccess;}};
