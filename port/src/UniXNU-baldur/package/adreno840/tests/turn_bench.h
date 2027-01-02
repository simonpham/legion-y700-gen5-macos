// SPDX-License-Identifier: MIT
// What NativeAdrenoPublish.cpp has around BaldurGpuTurn.inc, for the tests of that file and of BaldurGpuCopy.inc: gpu_turn_driver.cpp, gpu_copy_driver.cpp.
#pragma once
#include "driver_bench.h"

enum {THREAD_UNINT=0,THREAD_TIMED_OUT=1,THREAD_AWAKENED=0,NSEC_PER_USEC=1000};
enum : uint64_t {GpuClientVaStart=0x100000000};
static bool gContended;
static inline bool IOLockTryLock(IOLock *l) {if(gContended || l->held)return false;l->held=true;return true;}
static void (*gWhileAsleep)();
static bool g_lock_held();
static int IOLockSleepDeadline(IOLock *l,void *,uint64_t,int)
{CHECK(l->held);l->held=false;clock_us+=200;if(gWhileAsleep)gWhileAsleep();l->held=true;return THREAD_TIMED_OUT;}
static void IOSleep(unsigned ms) {CHECK(!g_lock_held());clock_us+=ms*1000;}
static void clock_interval_to_deadline(uint32_t n,uint32_t,uint64_t *out) {*out=n;}
namespace {
struct FenceWaiter {uint32_t fence;bool armed;FenceWaiter *next,*prev;};
struct Published {
    bool published=false;NativeAdrenoSubmit *submit=nullptr;NativeAdrenoRingClock clock{};IOLock *lock=nullptr;NativeAdrenoGpuContext *context=nullptr;
    uint32_t output_bits=40;IOLock *wake_lock=nullptr;FenceWaiter *waiters=nullptr;bool interrupts=false,wake_by_interrupt=true,retire_in_flight=false;
} g;
bool waitRetireIdleLockedDeadline(uint64_t) {CHECK(g.lock->held);return !g.retire_in_flight;}
void publishSharedStatus() {CHECK(g.lock->held);}
}
#include "BaldurGpuTurn.inc"
static bool g_lock_held() {return g.lock && g.lock->held;}
constexpr uint64_t kPicture=23166976;                      // of an IOSurface: 3040 x 1904 x 4 in whole 16 KiB pages
static IOMemoryDescriptor *surface(uint64_t bytes=kPicture)
{auto *d=new IOMemoryDescriptor;d->bytes=bytes;d->physical_base=fixture.next_physical;fixture.next_physical+=2*bytes+0x10000;++fixture.imports_live;return d;}
