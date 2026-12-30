/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* baldur: a program's job waits here, in the kernel, until the GPU has almost run out of work (JobOrder.h has the rule and why). Included in front of
 * NativeAdrenoPublish.cpp's dispatchWithScanoutWait by scripts/build-baldur-adreno840.py: it needs that file's globals. Everything runs under g.lock, and
 * a waiter sleeps on it, so nothing can come between the look that lets a job in and the job's own submission. The switch is debug.baldur_gpu_order. */
#include "JobOrder.h"
extern "C" volatile uint32_t baldur_gpu_order;
extern "C" void baldur_gpu_order_set(uint32_t on);
extern "C" int baldur_gpu_order_text(char *out,uint32_t bytes);
volatile uint32_t baldur_gpu_order=0;

namespace {
struct OrderWaiter {OrderWaiter *next;};
constinit baldur_job_order::Order gOrder{};     /* its rule about jobs that are alike: baldur_gpu_order 2 */
constinit baldur_job_order::Tally gOrderTally{};
OrderWaiter *gOrderFirst=nullptr;            /* those who wait, in the order they came: only the first one looks at the GPU */

bool orderOn() {return __atomic_load_n(&baldur_gpu_order,__ATOMIC_RELAXED);}
/* From the completion pass, once the finished jobs are retired. */
void orderWakeFirst() {if(gOrderFirst)IOLockWakeup(g.lock,gOrderFirst,true);}

void orderTakeTurn(const bool &live,int32_t pid,bool desktop,uint64_t *lockWait)
{
    /* Without the GPU's interrupt nobody would wake a waiter in time. */
    if(!orderOn() || desktop || !g.submit || !g.interrupts || !g.wake_by_interrupt || !g.clock.now_us)return;
    OrderWaiter me{nullptr},**last=&gOrderFirst;
    while(*last)last=&(*last)->next;
    *last=&me;
    const uint64_t came=g.clock.now_us(g.clock.cookie),began=mach_absolute_time();
    bool waited=false;
    while(live && orderOn()) {
        uint32_t us=baldur_job_order::Order::LookUs;
        if(gOrderFirst==&me) {
            const uint64_t now=g.clock.now_us(g.clock.cookie);
            while(gOrder.count && !g.submit->fencePending(gOrder.jobs[gOrder.first].fence))gOrder.finished(gOrder.jobs[gOrder.first].fence,now);
            us=gOrder.hold(pid,now);
            if(!us)break;
        }
        uint64_t deadline=0;
        clock_interval_to_deadline(us,NSEC_PER_USEC,&deadline);
        waited=true;
        (void)IOLockSleepDeadline(g.lock,&me,deadline,THREAD_UNINT);
    }
    for(last=&gOrderFirst;*last!=&me;)last=&(*last)->next;
    *last=me.next;
    orderWakeFirst();                        /* it looks once this one's job is in the line, or was refused */
    if(!waited)return;
    const uint64_t held=g.clock.now_us(g.clock.cookie)-came;
    gOrder.held(pid,held);gOrderTally.waited(held);
    if(lockWait)lockWait[LockSince]+=mach_absolute_time()-began;     /* asleep, not holding the lock */
}
}
/* From NativeAdrenoSubmit (scripts/baldur_adreno_submit.py): a job went into the line; a job is retired, after us on the GPU and all_us since it was given. */
extern "C" void baldur_job_given(uint32_t fence,int32_t pid,uint32_t bytes,uint64_t now) {gOrder.given(fence,pid,bytes,now);}
extern "C" void baldur_job_took(uint32_t fence,int32_t pid,uint32_t bytes,uint64_t us,uint64_t all_us,uint64_t now,bool desktop)
{
    gOrder.took(pid,bytes,us,now);gOrder.finished(fence,now);
    if(desktop)gOrderTally.done(all_us);
}
/* The switch; writing it begins a new count of what came of it. */
extern "C" void baldur_gpu_order_set(uint32_t on)
{
    if(g.lock)IOLockLock(g.lock);
    __atomic_store_n(&baldur_gpu_order,on,__ATOMIC_RELAXED);
    gOrder.alike=on>=2;
    gOrderTally=baldur_job_order::Tally{};
    orderWakeFirst();
    if(g.lock)IOLockUnlock(g.lock);
}
/* Asked twice for one answer (sysctl wants its size first), so it changes nothing. */
extern "C" int baldur_gpu_order_text(char *out,uint32_t bytes)
{
    if(!g.lock)return 0;
    IOLockLock(g.lock);
    const baldur_job_order::Tally tally=gOrderTally;
    IOLockUnlock(g.lock);
    return tally.text(out,bytes,baldur_gpu_order,snprintf);
}
