// SPDX-License-Identifier: BSD-2-Clause-Patent
// Whose job the GPU gets next. It has one line, first come, first served, and WindowServer stands in it like everybody else: behind a program that has
// handed in 32 jobs of 4 ms the desktop waited 120 ms for each picture (tools/ahead). So a program's job goes into the line only when the GPU has almost
// run out of work, LeadUs before that: the line is never empty and never long, and WindowServer, which does not wait here, stands behind one or two jobs.
// The jobs that wait do so in the kernel, in the order they came (BaldurJobOrder.inc). They have no fence yet, so fences still end in the order they
// were given, and a picture is still handed to WindowServer only once its job is in the line.
//
// How long a job will take nobody can say. Its program's last ones say between what: the shortest of them decides when the GPU could run dry, the
// longest how long WindowServer might have to wait. A job that takes longer than all of them counts as nearly done: then one more goes in.
// Which of the last ones: those whose commands were about as long. A picture is made of the same steps every time, one of 11 ms and a dozen of 0.05 ms in
// a real game; with each of the small ones taken for a big one the game's thread stood here for 18 ms in every picture. Without any like it, all of them.
//
// A game with one thread stands here itself, and what it stands it cannot calculate: with a picture of five jobs it lost 40 % of its pictures, because
// the GPU ran dry while it caught up (tools/ahead: gameloop, glloop). So a program whose job finds the line empty after it was held gets a longer lead,
// by what the GPU stood still but not by more than it was held, up to MostLeadUs; and it slowly goes back. Whoever keeps the line full never gets one.
//
// Free of IOKit: tests/job_order.cpp plays a GPU, a game and a desktop with exactly this code. The caller holds the driver's lock.
#ifndef BALDUR_JOB_ORDER_H
#define BALDUR_JOB_ORDER_H
#include <stdint.h>

namespace baldur_job_order {

struct Order {
    static constexpr uint32_t LeadUs = 1000;                 // work the GPU should always have in front of it, if there is any
    static constexpr uint32_t MostUs = 6000;                 // and what a second job may make of it at most
    static constexpr uint32_t MostLeadUs = 8000;             // the longest lead a program can get, one picture at 120 Hz: both grow by the same
    static constexpr uint32_t PauseUs = 50000;               // a line empty for longer: the program had nothing to do
    static constexpr uint32_t BackMs = 1;                    // a longer lead loses 1 us in so many ms
    static constexpr uint32_t LeastUs = 50, UnknownUs = 2000; // no job counts for less; a job of a program that is new here
    static constexpr uint32_t LookUs = 100000;               // a waiter looks again after this, whether somebody woke it or not
    static constexpr unsigned Jobs = 128, Programs = 24, Times = 48, Few = 8;    // of Times jobs only the last Few that are alike count

    struct Job { uint32_t fence, low, high, bytes; uint64_t given; };
    struct Program {
        int32_t pid; uint32_t times[Times], bytes[Times]; unsigned count; uint64_t last;       // how long its last jobs took, how long their commands were
        uint32_t more, held;       // us: its lead beyond LeadUs; how long its jobs were held since the line last ran dry
        uint64_t since;            // when more was last looked at
    };
    Job jobs[Jobs];                // in the line, the running one first
    unsigned first, count;
    uint64_t free_us;              // when the last finished job ended
    Program programs[Programs];

    bool alike;                    // the rule about commands of the same length; without it all of a program's jobs are alike

    // A job went into the line; its commands are so long.
    void given(uint32_t fence, int32_t pid, uint32_t bytes, uint64_t now)
    {
        Program *const p = find(pid);
        if (p) lead(*p, now);
        if (count == Jobs) first = (first + 1) % Jobs, --count;
        Job &job = jobs[(first + count++) % Jobs];
        job = Job{fence, UnknownUs, UnknownUs, bytes, now};
        if (!p) return;
        if (!alike || !between(*p, true, job)) between(*p, false, job);
        if (job.low < LeastUs) job.low = LeastUs;
        if (job.high < LeastUs) job.high = LeastUs;
    }

    // This one ended, and with it all before it.
    void finished(uint32_t fence, uint64_t now)
    {
        bool any = false;
        while (count && int32_t(jobs[first].fence - fence) <= 0) first = (first + 1) % Jobs, --count, any = true;
        if (any) free_us = now;
    }

    // A job of the program with commands so long took so long.
    void took(int32_t pid, uint32_t bytes, uint64_t us, uint64_t now)
    {
        Program *p = find(pid);
        if (!p) {
            p = &programs[0];
            for (Program &each : programs) if (each.last < p->last) p = &each;
            *p = Program{};
            p->pid = pid;
        }
        p->bytes[p->count % Times] = bytes;
        p->times[p->count++ % Times] = us > UINT32_MAX ? UINT32_MAX : uint32_t(us);
        if (p->count == 2 * Times) p->count = Times;
        p->last = now ? now : 1;
    }

    // The program's job was held for so long.
    void held(int32_t pid, uint64_t us)
    {
        if (Program *const p = find(pid)) p->held = us > MostLeadUs - p->held ? MostLeadUs : p->held + uint32_t(us);
    }

    // 0: the program's next job may go in. Otherwise look again after so many us, or when a job has ended.
    uint32_t hold(int32_t pid, uint64_t now) const
    {
        if (!count) return 0;
        const Program *const p = find(pid);
        const uint32_t more = p ? p->more : 0, least = LeadUs + more, most = MostUs + more;
        const Job &runs = jobs[first];
        const uint64_t began = runs.given > free_us ? runs.given : free_us, spent = now > began ? now - began : 0;
        uint64_t low = 0, high = 0;                          // of those behind the running one
        for (unsigned i = 1; i < count; ++i) low += jobs[(first + i) % Jobs].low, high += jobs[(first + i) % Jobs].high;
        const uint64_t runs_low = left(runs.low, spent), runs_high = left(runs.high, spent);
        uint64_t wait = 0;
        if (low >= least) return LookUs;                    // time alone changes nothing: the running one has to end
        if (runs_low + low >= least) wait = runs_low + low - least + 1;
        if (count > 1) {
            if (high >= most) return LookUs;
            if (runs_high + high >= most && runs_high + high - most + 1 > wait) wait = runs_high + high - most + 1;
        }
        return wait > LookUs ? LookUs : uint32_t(wait);
    }

private:
    // The shortest and the longest of the program's last few jobs, or of those whose commands were as long, to an eighth. False: there are none.
    static bool between(const Program &p, bool as_long, Job &job)
    {
        uint32_t low = UINT32_MAX, high = 0;
        const unsigned known = p.count < Times ? p.count : Times;
        unsigned found = 0;
        for (unsigned back = 1; back <= known && found < Few; ++back) {
            const unsigned i = (p.count - back) % Times;
            const uint32_t more = p.bytes[i] > job.bytes ? p.bytes[i] - job.bytes : job.bytes - p.bytes[i];
            if (as_long && more > job.bytes / 8) continue;
            ++found;
            if (p.times[i] < low) low = p.times[i];
            if (p.times[i] > high) high = p.times[i];
        }
        if (!found) return false;
        job.low = low, job.high = high;
        return true;
    }
    // Its next job goes in now: did the line run dry because its last ones were held?
    void lead(Program &p, uint64_t now) const
    {
        const uint64_t back = now > p.since ? (now - p.since) / (BackMs * 1000) : 0;
        if (back) p.more -= back < p.more ? uint32_t(back) : p.more, p.since = now;
        if (count) return;
        const uint64_t dry = now > free_us ? now - free_us : 0;
        if (dry < PauseUs) {
            p.more += uint32_t(dry < p.held ? dry : p.held);
            if (p.more > MostLeadUs - LeadUs) p.more = MostLeadUs - LeadUs;
        }
        p.held = 0;
    }
    static uint64_t left(uint64_t of, uint64_t spent) { return of > spent ? of - spent : 0; }
    const Program *find(int32_t pid) const
    {
        for (const Program &p : programs) if (p.last && p.pid == pid) return &p;
        return nullptr;
    }
    Program *find(int32_t pid) { return const_cast<Program *>(const_cast<const Order *>(this)->find(pid)); }
};

// What came of it, since the switch was turned last.
struct Tally {
    uint32_t held, longest_held;             // programs' jobs that waited here
    uint64_t held_us;
    uint32_t desktop, late, longest;         // WindowServer's jobs from handing in to done: all, over 8 ms, the longest in us
    uint64_t desktop_us;
    void waited(uint64_t us) { ++held; held_us += us; if (us > longest_held) longest_held = us > UINT32_MAX ? UINT32_MAX : uint32_t(us); }
    void done(uint64_t us) { ++desktop; desktop_us += us; late += us > 8000; if (us > longest) longest = us > UINT32_MAX ? UINT32_MAX : uint32_t(us); }
    template <typename Print> int text(char *out, uint32_t bytes, unsigned on, Print print) const
    {
        return print(out, bytes, "order %u: %u jobs of programs waited, %llu us on average, %u at most; the desktop's %u jobs were done after %llu us on average, "
                     "%u at most, %u of them after more than 8 ms", on, held, (unsigned long long)(held ? held_us / held : 0), longest_held, desktop,
                     (unsigned long long)(desktop ? desktop_us / desktop : 0), longest, late);
    }
};

}  // namespace baldur_job_order
#endif
