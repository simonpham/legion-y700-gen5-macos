// SPDX-License-Identifier: BSD-2-Clause-Patent
// After a hang the tablet restarts by itself instead of waiting in the crash-dump mode (HangRestart.h).
//   baldur-hang=0|absent  nothing; 1 only look at what is set; 2 restart
//   baldur-hang-test=1|2  a test with the owner beside the tablet, after baldur-hang-after=<s> (default 120): 1 nobody serves the hypervisor's watchdog any
//                         more, 2 a register of the DisplayPort block is read while its clock is off, which stops the bus
//   debug.baldur_hang     to read: 0 not looked, 1 cannot be told, 2 a crash dump, 3 a restart
#include "BaldurPlatform.h"
#include "BaldurSwitch.h"
#include "HangRestart.h"

extern "C" void boot_log_flush_now(void) __attribute__((weak_import));
extern "C" void boot_reset_watchdog_stop(void) __attribute__((weak_import));
extern "C" int native_ufs_store_sync(void) __attribute__((weak_import));

namespace {
constexpr uint64_t kDisplayPort = 0x09ad4000;                   // dp_display@9ad2000, the pixel part (p0): no clock without a monitor
baldur_hang::Report gReport;
uint32_t gTest;
struct sysctl_oid gOid;

struct Secure {
    void operator()(uint64_t (&x)[8]) const
    {
        register uint64_t x0 __asm__("x0") = x[0];
        register uint64_t x1 __asm__("x1") = x[1];
        register uint64_t x2 __asm__("x2") = x[2];
        register uint64_t x3 __asm__("x3") = x[3];
        register uint64_t x4 __asm__("x4") = x[4];
        register uint64_t x5 __asm__("x5") = x[5];
        register uint64_t x6 __asm__("x6") = x[6];
        register uint64_t x7 __asm__("x7") = x[7];
        __asm__ volatile("smc #0" : "+r"(x0), "+r"(x1), "+r"(x2), "+r"(x3), "+r"(x4), "+r"(x5), "+r"(x6), "+r"(x7) :: "memory", "x8", "x9", "x10", "x11",
                         "x12", "x13", "x14", "x15", "x16", "x17");
        x[0] = x0, x[1] = x1, x[2] = x2, x[3] = x3, x[6] = x6;
    }
};

int readSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    int changed;
    uint32_t now = uint32_t(gReport.after);
    return request->newptr ? EPERM : sysctl_io_number(request, now, sizeof now, &now, &changed);
}

void testThread(void *, wait_result_t)
{
    uint32_t after = 120;
    (void)PE_parse_boot_argn("baldur-hang-after", &after, sizeof after);
    BP_LOG("hang: test %u in %u s", gTest, after);
    for (uint32_t s = 0; s < after && !baldur_platform_leaving(); ++s) IOSleep(1000);
    if (!baldur_platform_leaving()) {
        BP_LOG("hang: test %u now", gTest);
        if (&native_ufs_store_sync) (void)native_ufs_store_sync();
        if (&boot_log_flush_now) boot_log_flush_now();
        if (gTest == 1) {
            if (&boot_reset_watchdog_stop) boot_reset_watchdog_stop();
        } else {
            BaldurPlatformWindow window;
            if (window.open(kDisplayPort, 0x1000)) BP_LOG("hang: the register answered %08x, no hang", window.rd(0));
            window.close();
        }
    }
    (void)thread_terminate(current_thread());
}
}  // namespace

// BootLog.c, the first of the early start: before any driver, on the only thread there is.
extern "C" void baldur_hang_arrange(void)
{
    uint32_t level = 0;
    if (!PE_parse_boot_argn("baldur-hang", &level, sizeof level)) return;
    Secure secure;
    gReport = baldur_hang::arrange(secure, level);
}

// Later, when the log and the switches are there.
void baldur_platform_hang(uint32_t level)
{
    static const char *const names[] = {"not looked", "cannot be told", "a crash dump, which waits for the power key", "a restart"};
    const auto &r = gReport;
    BP_LOG("hang: level %u, what follows one: %s; word %#llx was %08x (read %lld), %s (write %lld), now %08x; debug stop off: %lld", level,
           names[uint32_t(r.after)], (unsigned long long)baldur_hang::kWord, r.before, (long long)r.read, r.changed ? "changed" : "left",
           (long long)r.write, r.now, (long long)r.debugStop);
    baldur_switch::publish(gOid, "baldur_hang", readSysctl, "What the tablet does after a hang: 0 not looked, 1 cannot be told, 2 a crash dump, 3 a restart",
                           baldur_switch::Who::Root);
    if (PE_parse_boot_argn("baldur-hang-test", &gTest, sizeof gTest) && (gTest == 1 || gTest == 2)) (void)baldur_platform_thread(testThread, "baldur-hang-test");
}
