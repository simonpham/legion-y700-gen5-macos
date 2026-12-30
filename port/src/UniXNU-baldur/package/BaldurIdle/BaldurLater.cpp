// SPDX-License-Identifier: BSD-2-Clause-Patent
// A core that is called out of idle for nothing costs a wake-up, and more than half of all wake-ups here were such calls between cores (BACKLOG 113 of the notes).
// CallLater.h says how a call waits a moment and is taken back. This is its place in the kernel: patches/unixnu/0011 asks here before it sends a deferred call and
// tells of the ones taken back and of the core's timer; patches/xnu-12377/0143 lets the kernel set its timer through here.
//
//   baldur-call-later=<us>      how long a deferred call waits, 0..200; Apple's cores wait 64. 0, the default: every call goes out at once, as before, and only the
//                               two numbers below are counted
//   debug.baldur_call_later     the same while macOS runs
//   debug.baldur_calls          deferred calls asked for and asked back; of those that waited: taken back, sent by the timer, sent because the core went idle
#include <IOKit/IOLib.h>
#include <kern/cpu_number.h>
#include <pexpert/pexpert.h>
#include "BaldurLater.h"
#include "BaldurSwitch.h"
#include "CallLater.h"

extern "C" {
struct armcpu_later {                                                                   // patches/unixnu/0011
    int (*keep)(unsigned from, unsigned to);
    void (*take_back)(unsigned self, unsigned to);
    int (*ring)(unsigned self);
};
void armcpu_call_later(const struct armcpu_later *board) __attribute__((weak_import));
void armcpu_call_now(unsigned from, unsigned to) __attribute__((weak_import));
bool baldur_set_timer_func(void (*set)(uint32_t ticks));                                // patch 0143; else BaldurIdleDefaults.c
}

#define LOG(format, ...) IOLog("BALDUR Idle: " format "\n", ##__VA_ARGS__)

namespace {

constexpr unsigned kCores = 8;
constexpr uint32_t kMost = 200;

struct Here {
    uint64_t now() const
    {
        uint64_t at;
        __asm__ volatile("isb\n\tmrs %0, cntvct_el0" : "=r"(at)::"memory");
        return at;
    }
    uint64_t timer() const
    {
        uint64_t at;
        __asm__ volatile("mrs %0, cntv_cval_el0" : "=r"(at));
        return at;
    }
    void setTimer(uint64_t at) const { __asm__ volatile("msr cntv_cval_el0, %0\n\tisb" ::"r"(at) : "memory"); }
    void call(unsigned from, unsigned to) const { armcpu_call_now(from, to); }
};
Here gHere;
baldur_idle::CallLater<Here, kCores> gLater;
struct alignas(128) Asked {uint64_t calls, back;} gAsked[kCores];       // by its own core only
uint32_t gUs;                                                           // what was asked for
volatile uint64_t gWait;                                                // the same in ticks
bool gInstalled;
uint64_t gHz;

// This core's timer can ring: the kernel turns it off when the core stands still.
inline bool rings()
{
    uint64_t control;
    __asm__ volatile("mrs %0, cntv_ctl_el0" : "=r"(control));
    return (control & 3) == 1;
}

// All of these: interrupts masked, on the core named first.
int keep(unsigned from, unsigned to)
{
    if (from >= kCores || to >= kCores) return 0;
    ++gAsked[from].calls;
    const uint64_t wait = gWait;
    if (!wait || !rings()) return 0;
    gLater.keep(gHere, from, to, wait);
    return 1;
}
void takeBack(unsigned self, unsigned to)
{
    if (self >= kCores || to >= kCores) return;
    ++gAsked[self].back;
    gLater.takeBack(gHere, self, to);
}
int ring(unsigned self) { return self < kCores && gLater.ring(gHere, self); }
void kernelTimer(uint32_t ticks)                // what the kernel would have written to CNTV_TVAL
{
    const uint64_t at = gHere.now() + uint64_t(int64_t(int32_t(ticks)));
    const unsigned self = unsigned(cpu_number());
    if (self < kCores) gLater.timer(gHere, self, at);
    else gHere.setTimer(at);
}
const armcpu_later kBoard = {keep, takeBack, ring};

void apply() { __atomic_store_n(&gWait, gUs * gHz / 1000000, __ATOMIC_RELEASE); }

int laterSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    int changed;
    uint32_t wanted;
    const int error = baldur_switch::number(oid, request, gUs, 0, kMost, &wanted, &changed);
    if (error || !changed) return error;
    __atomic_store_n(&gUs, wanted, __ATOMIC_RELEASE);
    apply();
    return 0;
}

int callsSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    char text[160];
    uint64_t calls = 0, back = 0;
    for (const Asked &a : gAsked) calls += __atomic_load_n(&a.calls, __ATOMIC_RELAXED), back += __atomic_load_n(&a.back, __ATOMIC_RELAXED);
    const baldur_idle::CallsKept n = gLater.counts();
    const int length = scnprintf(text, sizeof text, "asked %llu back %llu, waited %llu: taken back %llu, sent by the timer %llu, at idle %llu", calls, back, n.kept,
                                 n.taken, n.rang, n.idle);
    return SYSCTL_OUT(request, text, size_t(length) + 1);
}
struct sysctl_oid gLaterOid, gCallsOid;

}  // namespace

namespace baldur_later {

void publish()
{
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(gHz));
    if (!&armcpu_call_later || !&armcpu_call_now || !baldur_set_timer_func(kernelTimer)) {
        LOG("this kernel lacks patch 0143-baldur-timer-setter or the framework its 0011: calls between cores cannot wait");
        return;
    }
    armcpu_call_later(&kBoard);
    gInstalled = true;
    uint32_t us = 0;
    if (PE_parse_boot_argn("baldur-call-later", &us, sizeof us)) gUs = us < kMost ? us : kMost;
    apply();
    baldur_switch::publish(gLaterOid, "baldur_call_later", laterSysctl, "microseconds a call to an idle core waits, so that it can be taken back; 0: none waits",
                           baldur_switch::Who::Screen);
    baldur_switch::publishText(gCallsOid, "baldur_calls", callsSysctl, "deferred calls between cores: asked for, asked back, and what became of those that waited");
}

void idle(unsigned self) { if (gInstalled && self < kCores) gLater.idle(gHere, self); }

// Else it would keep a call for good, and the core it is for would never come: the sleep waits for all of them.
void stand(unsigned self) { if (gInstalled && self < kCores) gLater.stand(gHere, self); }

}  // namespace baldur_later
