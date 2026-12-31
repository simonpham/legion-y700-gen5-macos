// SPDX-License-Identifier: BSD-2-Clause-Patent
// When a program's jobs began and ended on the GPU, in the processor's time: what Metal calls GPUStartTime and GPUEndTime. The ring has the GPU write its own
// clock down in front of every job and behind it (NativeAdrenoRing.cpp, stamp()); here the two stamps become times of the processor and wait to be asked for.
// Without them the Metal driver took the moment a job was handed over and the moment its end was heard of: a job behind two others seemed to take three times
// as long, and one whose hand-over lasted seemed to take nothing. A game that lowers its resolution by these times does so for nothing.
//
// No register is read for it. How far the clocks are apart follows from the jobs: none begins before it was given or ends after the driver has seen it end.
// The GPU's clock begins anew after a deep rest; the first job after it contradicts what was known, and the search begins anew as well.
// Free of IOKit: tests/job_times.cpp drives exactly this code.
#ifndef BALDUR_JOB_TIMES_H
#define BALDUR_JOB_TIMES_H
#include <stdint.h>

namespace baldur_job_times {

constexpr uint64_t kMostTicks = 19200000ull * 60;                     // a job of more than a minute: the stamps are another job's
constexpr int64_t ticks(uint64_t us) {return int64_t(us * 96 / 5);}   // 19.2 MHz
constexpr uint64_t ns(int64_t ticks) {return uint64_t(ticks) * 625 / 12;}

// The processor's clock less the GPU's, in ticks: somewhere from `low` to `high`. `high` is the job whose end was noticed fastest, so it is the better guess.
struct Offset {
    int64_t low, high;
    bool known;
    void note(uint64_t begin, uint64_t end, uint64_t given_us, uint64_t seen_us)
    {
        const int64_t least = ticks(given_us) - int64_t(begin), most = ticks(seen_us + 1) - int64_t(end);
        if (!known || least > high || most < low) low = least, high = most, known = true;
        else low = least > low ? least : low, high = most < high ? most : high;
    }
};

struct Table {
    static constexpr unsigned Rows = 4096;                            // several seconds of a busy desktop: the Metal driver asks when the program does
    struct Row {
        uint32_t fence;                                               // 0: empty, or being written
        int32_t pid;
        uint64_t begin_ns, end_ns;
    } rows[Rows];
    Offset offset;

    // The caller holds the driver's lock. stamped: both stamps are this job's; else the job is told from the end of the one before it.
    void note(uint32_t fence, int32_t pid, bool stamped, uint64_t begin, uint64_t end, uint64_t given_us, uint64_t seen_us, uint64_t took_us)
    {
        Row &r = rows[fence % Rows];
        __atomic_store_n(&r.fence, 0, __ATOMIC_SEQ_CST);
        if (stamped && end > begin && end - begin < kMostTicks && given_us && seen_us >= given_us) {
            offset.note(begin, end, given_us, seen_us);
            __atomic_store_n(&r.begin_ns, ns(int64_t(begin) + offset.high), __ATOMIC_SEQ_CST);
            __atomic_store_n(&r.end_ns, ns(int64_t(end) + offset.high), __ATOMIC_SEQ_CST);
        } else {
            __atomic_store_n(&r.begin_ns, (seen_us - (took_us < seen_us ? took_us : seen_us)) * 1000, __ATOMIC_SEQ_CST);
            __atomic_store_n(&r.end_ns, seen_us * 1000, __ATOMIC_SEQ_CST);
        }
        __atomic_store_n(&r.pid, pid, __ATOMIC_SEQ_CST);
        __atomic_store_n(&r.fence, fence, __ATOMIC_SEQ_CST);
    }
    // From the start of the job `first` to the end of the job `last`. Only a program's own jobs; false: not known, or no longer.
    bool read(uint32_t first, uint32_t last, int32_t pid, uint64_t *begin_ns, uint64_t *end_ns) const
    {
        Row a, b;
        if (!copy(first, pid, a) || !copy(last, pid, b) || b.end_ns < a.begin_ns) return false;
        *begin_ns = a.begin_ns, *end_ns = b.end_ns;
        return true;
    }

private:
    bool copy(uint32_t fence, int32_t pid, Row &to) const
    {
        const Row &r = rows[fence % Rows];
        if (!fence || __atomic_load_n(&r.fence, __ATOMIC_SEQ_CST) != fence) return false;
        to.pid = __atomic_load_n(&r.pid, __ATOMIC_SEQ_CST);
        to.begin_ns = __atomic_load_n(&r.begin_ns, __ATOMIC_SEQ_CST);
        to.end_ns = __atomic_load_n(&r.end_ns, __ATOMIC_SEQ_CST);
        return __atomic_load_n(&r.fence, __ATOMIC_SEQ_CST) == fence && to.pid == pid;
    }
};

}  // namespace baldur_job_times
#endif
