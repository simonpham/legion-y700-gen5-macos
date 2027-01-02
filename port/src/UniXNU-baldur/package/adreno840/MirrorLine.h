// SPDX-License-Identifier: MIT
// One client's copies in the order they were asked for (BaldurMirror.inc). The window server shows a copy's target to others as soon as its request is
// answered, so a request puts the copy into the GPU's line before it is: whoever reads the target stands behind it there. Only two things are left to a
// thread: copies that have to wait for somebody's event first, with everything asked after them, and telling how each one ended.
//
// Free of IOKit: tests/mirror_line.cpp runs exactly this with threads. Job has: Job *next; bool sent, waits; int status. Kernel brings:
//   void lock(), unlock()               around the line; give() is called with it held
//   void sleep()                        with the lock held, until wake(); may come back early
//   void wake()
//   void pause()                        a moment, without the lock
//   uint64_t ms()                       a clock
//   int give(Job &)                     into the GPU's line. kBusy: no room now; 0: there; anything else: it will not be done
//   void await(Job &, const bool &)     the events of a job that waits; comes back soon after the flag is set
//   int end(Job &)                      sleeps until the GPU is through with it
//   void finish(Job &)                  tells how it ended, job.status, and gives back what it holds. The job is gone afterwards
#pragma once
#include <stdint.h>

namespace baldur_mirror {

template <class Kernel, class Job, int kBusy, int kGivenUp>
struct Line {
    static constexpr uint64_t kPatience = 2000;     // ms
    Kernel kernel;
    Job *first = nullptr;
    bool closed = false;

    // False: the client is closed and the job still the caller's.
    bool put(Job *job)
    {
        kernel.lock();
        const bool open = !closed;
        if (open) {
            bool clear = !job->waits;
            Job **at = &first;
            for (; *at; at = &(*at)->next) clear = clear && (*at)->sent;
            if (clear) send(*job);
            *at = job;
            kernel.wake();
        }
        kernel.unlock();
        return open;
    }
    void close()
    {
        kernel.lock();
        __atomic_store_n(&closed, true, __ATOMIC_RELEASE);
        kernel.wake();
        kernel.unlock();
    }
    // The thread. Comes back when the client is closed and every job told.
    void run()
    {
        kernel.lock();
        for (;;) {
            while (!first && !closed) kernel.sleep();
            Job *const job = first;
            if (!job) break;
            const bool sent = job->sent;
            kernel.unlock();
            if (!sent) {
                if (job->waits) kernel.await(*job, closed);
                // Those before it have ended, so there is room as soon as other clients' have. Not for ever: the window server waits for the answer. By the
                // clock: a look can take a tenth of a second itself, when the GPU is stuck.
                for (const uint64_t from = kernel.ms();;) {
                    kernel.lock();
                    send(*job);
                    const bool there = job->sent;
                    if (!there && kernel.ms() - from >= kPatience) job->sent = true, job->status = kGivenUp;
                    const bool on = job->sent;
                    kernel.unlock();
                    if (on) break;
                    kernel.pause();
                }
            }
            if (!job->status) job->status = kernel.end(*job);
            kernel.lock();
            first = job->next;
            kernel.unlock();
            kernel.finish(*job);
            kernel.lock();
        }
        kernel.unlock();
    }

private:
    void send(Job &job)
    {
        const int status = kernel.give(job);
        if (status != kBusy) job.sent = true, job.status = status;
    }
};

}  // namespace baldur_mirror
