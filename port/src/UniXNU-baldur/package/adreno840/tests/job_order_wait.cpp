// SPDX-License-Identifier: BSD-2-Clause-Patent
// BaldurJobOrder.inc with real threads: programs that hand in jobs, a GPU that works through them, a desktop, a program that ends while it waits, and the
// switch turned meanwhile. Nobody may be forgotten or overtaken, and the desktop's wait must be short.
#include <atomic>
#include <cassert>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <map>
#include <mutex>
#include <thread>
#include <vector>
#define CHECK(what) do { if (!(what)) { fprintf(stderr, "job_order_wait.cpp:%d: %s\n", __LINE__, #what); _Exit(1); } } while (0)

// ---- what NativeAdrenoPublish.cpp has around it ----
struct IOLock { std::mutex mutex; std::map<const void *, std::condition_variable> sleepers; std::mutex names; std::condition_variable &of(const void *e) { std::lock_guard l(names); return sleepers[e]; } };
enum { THREAD_UNINT, THREAD_TIMED_OUT = 1, NSEC_PER_USEC = 1000 };
static uint64_t mach_absolute_time() { return uint64_t(std::chrono::steady_clock::now().time_since_epoch().count()); }
static void clock_interval_to_deadline(uint32_t n, uint32_t unit, uint64_t *out) { *out = mach_absolute_time() + uint64_t(n) * unit; }
static void IOLockLock(IOLock *l) { l->mutex.lock(); }
static void IOLockUnlock(IOLock *l) { l->mutex.unlock(); }
static void IOLockWakeup(IOLock *l, const void *event, bool) { l->of(event).notify_all(); }
static int IOLockSleepDeadline(IOLock *l, const void *event, uint64_t deadline, int)
{
    std::unique_lock held(l->mutex, std::adopt_lock);
    const auto r = l->of(event).wait_until(held, std::chrono::steady_clock::time_point(std::chrono::steady_clock::duration(deadline)));
    held.release();
    return r == std::cv_status::timeout ? THREAD_TIMED_OUT : 0;
}
struct Submit { std::atomic<uint32_t> written{0}; bool fencePending(uint32_t f) { return int32_t(f - written) > 0; } } gSubmit;
static struct {
    IOLock *lock = new IOLock;
    Submit *submit = &gSubmit;
    bool interrupts = true, wake_by_interrupt = true;
    struct { uint64_t (*now_us)(void *) = [](void *) { return mach_absolute_time() / 1000; }; void *cookie = nullptr; } clock;
} g;
enum { LockWaited, LockHeld, LockSince, LockClockWords };
#include "../BaldurJobOrder.inc"

// ---- the GPU ----
struct InLine { uint32_t fence; int pid; uint32_t us; uint64_t given; };
static std::deque<InLine> gLine;
static uint32_t gFence;
static std::atomic<bool> gStop{false};
static std::vector<int> gTook;                               // whose job went in, in this order
static std::vector<double> gDesk;
static uint32_t put(int pid, uint32_t us)                    // under the lock
{
    const uint64_t now = g.clock.now_us(nullptr);
    gLine.push_back({++gFence, pid, us, now}); gTook.push_back(pid); baldur_job_given(gFence, pid, us, now);
    return gFence;
}
static void chip()
{
    while (!gStop) {
        IOLockLock(g.lock); const bool any = !gLine.empty(); const InLine job = any ? gLine.front() : InLine{}; IOLockUnlock(g.lock);
        if (!any) { std::this_thread::sleep_for(std::chrono::microseconds(20)); continue; }
        const uint64_t end = mach_absolute_time() + uint64_t(job.us) * 1000;
        while (mach_absolute_time() < end) {}
        g.submit->written = job.fence;                       // the fence is written; the completion pass comes with the interrupt
        IOLockLock(g.lock);
        const uint64_t now = g.clock.now_us(nullptr);
        gLine.pop_front();
        baldur_job_took(job.fence, job.pid, job.us, job.us, now - job.given, now, job.pid == 1);
        if (job.pid == 1) gDesk.push_back((now - job.given) / 1e3);
        orderWakeFirst();
        IOLockUnlock(g.lock);
    }
}
static std::atomic<unsigned> gJobs[8];
static bool gLive[8] = {true, true, true, true, true, true, true, true};
static void program(int pid, uint32_t us, unsigned jobs)
{
    for (unsigned n = 0; n < jobs && !gStop; ++n) {
        IOLockLock(g.lock);
        uint64_t clocks[LockClockWords] = {};
        orderTakeTurn(gLive[pid], pid, false, clocks);
        const bool alive = gLive[pid];
        if (alive) put(pid, us), ++gJobs[pid];
        IOLockUnlock(g.lock);
        if (!alive) return;
    }
}
static void desktop() { while (!gStop) { IOLockLock(g.lock); orderTakeTurn(gLive[1], 1, true, nullptr); put(1, 200); IOLockUnlock(g.lock); std::this_thread::sleep_for(std::chrono::microseconds(8333)); } }

int main()
{
    std::thread gpu(chip);
    char text[320];
    {   // The switch is off: everybody goes in at once, as before.
        const uint64_t from = mach_absolute_time(); program(2, 2000, 50); CHECK(mach_absolute_time() - from < 40000000);
        while (true) { IOLockLock(g.lock); const bool empty = gLine.empty(); IOLockUnlock(g.lock); if (empty) break; std::this_thread::sleep_for(std::chrono::milliseconds(1)); }
        (void)baldur_gpu_order_text(text, sizeof text); CHECK(!strncmp(text, "order 0: 0 jobs", 15));
    }
    for (const unsigned rule : {1u, 2u}) {
    baldur_gpu_order_set(rule); gLive[4] = true; for (auto &n : gJobs) n = 0; gStop = false; gDesk.clear(); gTook.clear();
    std::vector<std::thread> all; all.emplace_back(desktop);
    for (int pid = 2; pid < 6; ++pid) all.emplace_back(program, pid, pid == 5 ? 300 : 3000, 100000);
    std::this_thread::sleep_for(std::chrono::milliseconds(1500));
    IOLockLock(g.lock); gLive[4] = false; const unsigned had = gJobs[4]; IOLockUnlock(g.lock);           // one program ends in the middle
    std::this_thread::sleep_for(std::chrono::milliseconds(700));
    CHECK(gJobs[4] == had);
    std::vector<double> desk; std::vector<int> took;
    IOLockLock(g.lock); desk = gDesk; took = gTook; IOLockUnlock(g.lock);
    double most = 0, sum = 0; unsigned late = 0; for (double w : desk) sum += w, most = std::max(most, w), late += w > 8;
    printf("%zu jobs of the desktop: %.1f ms on average, %.1f at most, %u over 8 ms; programs: %u %u %u %u jobs\n", desk.size(), sum / desk.size(), most, late, +gJobs[2], +gJobs[3], +gJobs[4], +gJobs[5]);
    CHECK(desk.size() > 150); CHECK(sum / desk.size() < 6); CHECK(late * 20 < desk.size());
    CHECK(gJobs[3] * 10 > gJobs[2] * 9 && gJobs[2] * 10 > gJobs[3] * 9 && gJobs[2] > 100);          // by turns
    unsigned run = 0, longest = 0; int last = 0; for (int pid : took) if (pid != 1) { run = pid == last ? run + 1 : 1; last = pid; longest = std::max(longest, run); }
    CHECK(longest <= 3);                                     // nobody goes twice while another one waits (a program may be on its way back from its last job)
    (void)baldur_gpu_order_text(text, sizeof text); CHECK(strncmp(text, rule == 1 ? "order 1: 0 jobs" : "order 2: 0 jobs", 15)); (void)baldur_gpu_order_text(text, sizeof text); CHECK(strncmp(text, rule == 1 ? "order 1: 0 jobs" : "order 2: 0 jobs", 15)); puts(text);      // sysctl asks twice
    baldur_gpu_order_set(0);                                    // turned off: whoever waits goes on
    const unsigned now = gJobs[2]; std::this_thread::sleep_for(std::chrono::milliseconds(300)); CHECK(gJobs[2] > now + 100);
    gStop = true; for (auto &t : all) t.join(); gpu.join();
    CHECK(!gOrderFirst);
    gLine.clear(); gOrder = baldur_job_order::Order{}; gSubmit.written = gFence;
    if (rule == 1) gStop = false, gpu = std::thread(chip);
    }
    printf("job_order_wait: all right\n");
}
