// SPDX-License-Identifier: BSD-2-Clause-Patent
// baldur-hyplog: the hypervisor's own log (SecureLog.h) in ours. 1: its last lines at the start, then nothing until the SOCCP reports a crash; from
// then on what is new, ten times a second: a stop of the whole tablet leaves two to five seconds for it. 2, for tests: once a second all the time.
// Reads only.
#include "BaldurPlatform.h"
#include "SecureLog.h"

namespace {
constexpr unsigned kLookMs = 1000, kCrashMs = 100, kCrashLooks = 100;
constexpr uint32_t kAtStart = 12, kAtOnce = 40;
BaldurPlatformWindow gPage;
baldur_secure::Log<BaldurPlatformWindow> gLog(gPage);
IOLock *gLock;
uint64_t gSeen;
uint32_t gFaults;
bool gReady, gWatched;
uint32_t gLevel;

// Under the lock.
void tell(uint32_t most)
{
    if (const uint32_t faults = gLog.faults(); faults != gFaults) {
        BP_LOG("hypervisor: %u faults of the second stage, %u before", faults, gFaults);
        gFaults = faults;
    }
    const uint64_t end = gLog.end();
    if (end == gSeen) return;
    (void)gLog.tell(gSeen, most, [](const char *line) { BP_LOG("hypervisor: %s", line); });
    gSeen = end;
}

bool open()
{
    BaldurPlatformWindow shared;
    if (!(gLock = IOLockAlloc()) || !shared.open(baldur_secure::kShared, baldur_secure::kSharedBytes)) return false;
    const uint32_t place = shared.rd(baldur_secure::kPlaceAt), bytes = shared.rd(baldur_secure::kBytesAt);
    shared.close();
    BP_LOG("hypervisor: its log is said to be at %#x, %#x bytes", place, bytes);
    return baldur_secure::plausible(place, bytes) && gPage.open(place, bytes) && gLog.open(bytes);
}

void look()
{
    IOLockLock(gLock);
    tell(kAtOnce);
    IOLockUnlock(gLock);
}

void crashThread(void *, wait_result_t)
{
    for (unsigned n = 0; n < kCrashLooks; ++n, IOSleep(kCrashMs)) look();
    IOLockLock(gLock);
    BP_LOG("hypervisor: looked for %u s after the crash, %u faults of the second stage", kCrashLooks * kCrashMs / 1000, gLog.faults());
    IOLockUnlock(gLock);
    (void)thread_terminate(current_thread());
}

void secureThread(void *, wait_result_t)
{
    if (!open()) {
        BP_LOG("hypervisor: no log to read");
        (void)thread_terminate(current_thread());
        return;
    }
    IOLockLock(gLock);
    gFaults = gLog.faults();
    BP_LOG("hypervisor: its log is open, %u faults of the second stage", gFaults);
    tell(kAtStart);
    IOLockUnlock(gLock);
    __atomic_store_n(&gReady, true, __ATOMIC_RELEASE);
    for (; gLevel >= 2 && !baldur_platform_leaving(); IOSleep(kLookMs)) look();
    (void)thread_terminate(current_thread());
}
}  // namespace

void baldur_secure_log_crash(void)
{
    if (__atomic_load_n(&gReady, __ATOMIC_ACQUIRE) && !__atomic_exchange_n(&gWatched, true, __ATOMIC_ACQ_REL))
        (void)baldur_platform_thread(crashThread, "baldur-secure-crash");
}

void baldur_platform_secure_log(uint32_t level)
{
    gLevel = level;
    (void)baldur_platform_thread(secureThread, "baldur-secure-log");
}
