// SPDX-License-Identifier: BSD-2-Clause-Patent
// Which program uses the GPU, and for how long: every finished job's time, added up for the program that gave it. Some programs say nothing in the log
// (Chrome's sandboxed helpers), and the log cannot tell who keeps the GPU busy either. The time is the driver's clock, from the end of the job before to
// this one's: of jobs that are found finished together the first gets it all. Exact with the boot word gpu-timeline=1 (the GPU's own stamps).
//   sysctl -n debug.baldur_gpu_programs     since the start; tools/gpu-programs.py makes shares of a span out of two of them
//   sysctl -n debug.baldur_gpu_long         the 8 longest jobs since the start and the newest 16 over 8 ms, as UniXNU's driver keeps them
//   Activity Monitor and others             ask the accelerator and each program's connection in the registry, as on Apple's chips (GpuUse.cpp)
// Free of IOKit: tests/gpu_use.cpp drives exactly this code.
#ifndef BALDUR_GPU_USE_H
#define BALDUR_GPU_USE_H
#include <stddef.h>
#include <stdint.h>

namespace baldur_gpu_use {

struct Row {
    int32_t pid;                   // 0: the kernel, whose jobs turn the pictures for the panel
    char name[33];
    uint32_t jobs, slow, longest;  // slow: over 16 ms; longest in us
    uint64_t us;
    uint64_t last_us;              // when its last job ended
    const void *shown;             // the one connection that tells macOS this program's time: a program can have several, and macOS adds them up
};

// How busy the GPU was, in percent, since the look before the last second: worked out when somebody asks, so it costs nothing while nobody does.
struct Load {
    static constexpr uint64_t Span = 1000000;                   // us
    uint64_t at[2], busy[2];                                    // two looks, the older one first
    uint32_t percent(uint64_t now_us, uint64_t busy_us)
    {
        if (now_us - at[1] >= Span) at[0] = at[1], busy[0] = busy[1], at[1] = now_us, busy[1] = busy_us;
        const uint64_t span = now_us - at[0], work = busy_us - busy[0];
        return !span || busy_us < busy[0] ? 0 : work >= span ? 100 : uint32_t(work * 100 / span);
    }
};

struct Table {
    static constexpr unsigned Rows = 48, Shown = 20;
    Row rows[Rows];
    unsigned used;
    Row others;                    // programs that had to make room: the ones that used the GPU least
    uint64_t busy_us;              // of all of them

    // name(pid, text, bytes) is asked once, at a program's first job. The caller holds the driver's lock.
    template <typename Name> void note(int32_t pid, uint64_t us, uint64_t now_us, Name name)
    {
        busy_us += us;
        Row *row = find(pid);
        if (!row) {
            if (used < Rows) row = &rows[used];
            else {
                row = &rows[0];
                for (Row &r : rows) if (r.us < row->us) row = &r;
                add(others, row->us, row->jobs, row->slow, row->longest);
            }
            *row = Row{};
            row->pid = pid;
            if (pid) name(pid, row->name, int(sizeof row->name));
            if (used < Rows) ++used;
        }
        add(*row, us, 1, us > 16000, us > UINT32_MAX ? UINT32_MAX : uint32_t(us));
        row->last_us = now_us;
    }

    // The program's row if this connection is the one that tells its time; the first that asks is. A row without jobs does not exist yet.
    // Without the lock: a row that makes room for another program at this moment gives one odd number.
    const Row *told(int32_t pid, const void *connection)
    {
        Row *const row = pid ? find(pid) : nullptr;
        if (!row) return nullptr;
        const void *nobody = nullptr;
        return __atomic_compare_exchange_n(&row->shown, &nobody, connection, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE) || nobody == connection ? row : nullptr;
    }
    // The connection is gone: the program's next one may tell. The time stays.
    void forget(int32_t pid, const void *connection)
    {
        if (Row *const row = pid ? find(pid) : nullptr) (void)__atomic_compare_exchange_n(&row->shown, &connection, nullptr, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
    }

    // One line a program, the busiest first: "pid ms jobs slow longest-ms name". A reader without the lock can see a job counted by half.
    template <typename Print> size_t text(char *out, size_t bytes, uint64_t now_us, Print print) const
    {
        size_t at = 0;
        const auto line = [&](const Row &r, const char *name) {
            const int n = print(out + at, bytes - at, "%d %llu %u %u %u %s\n", r.pid, (unsigned long long)(r.us / 1000), r.jobs, r.slow, r.longest / 1000, name);
            if (n > 0) at = at + size_t(n) < bytes ? at + size_t(n) : bytes - 1;
        };
        const int n = print(out, bytes, "at %llu ms: pid ms jobs over-16-ms longest-ms name\n", (unsigned long long)(now_us / 1000));
        at = n > 0 && size_t(n) < bytes ? size_t(n) : 0;
        uint64_t shown = 0;
        static_assert(Rows <= 64, "one bit a row");
        Row rest = others;
        for (unsigned k = 0; k < used; ++k) {
            unsigned best = Rows;
            for (unsigned i = 0; i < used; ++i) if (!(shown >> i & 1) && (best == Rows || rows[i].us > rows[best].us)) best = i;
            shown |= uint64_t(1) << best;
            const Row &r = rows[best];
            if (k < Shown) line(r, r.pid ? r.name[0] ? r.name : "?" : "kernel, turning pictures");
            else add(rest, r.us, r.jobs, r.slow, r.longest);
        }
        rest.pid = -1;
        if (rest.jobs) line(rest, "all others");
        return at;
    }

private:
    Row *find(int32_t pid)
    {
        for (unsigned i = 0; i < used; ++i) if (rows[i].pid == pid) return &rows[i];
        return nullptr;
    }
    static void add(Row &r, uint64_t us, uint32_t jobs, uint32_t slow, uint32_t longest)
    {
        r.us += us;
        r.jobs += jobs;
        r.slow += slow;
        if (longest > r.longest) r.longest = longest;
    }
};

// One of the driver's rows about a long job (NativeAdrenoSubmit::noteJobTime), taken apart. An empty row has no time.
struct LongJob {
    uint32_t fence, parts, bytes, level;    // parts and bytes of its command stream; level: of the clock, 0 is the lowest
    int32_t pid;
    uint64_t us, waited_us, given_us;       // on the GPU; from the program's call to the end; when the program gave it, the driver's clock
    bool exact;                             // by the GPU's own stamps (gpu-timeline=1); else by when the driver saw the end
    static LongJob from(const volatile uint64_t (&row)[8])
    {
        LongJob j{};
        j.fence = uint32_t(row[0]), j.parts = uint32_t(row[0] >> 32 & 0xff), j.exact = (row[0] >> 52 & 0xf) == 1;
        j.us = row[1], j.bytes = uint32_t(row[2] > UINT32_MAX ? UINT32_MAX : row[2]);
        j.pid = int32_t(uint32_t(row[3])), j.level = uint32_t(row[3] >> 40 & 0xffff);
        j.given_us = row[5], j.waited_us = row[6];
        return j;
    }
};

// One line a job: the longest first, or as they came. name(pid, text, bytes) as above; a program that has ended has none.
template <typename Print, typename Name> size_t long_text(char *out, size_t bytes, const char *title, const volatile uint64_t (*rows)[8], unsigned count,
                                                          bool longest_first, Print print, Name name)
{
    const int n = print(out, bytes, "%s: at-ms gpu-ms since-given-ms fence parts bytes level exact pid name\n", title);
    size_t at = n > 0 && size_t(n) < bytes ? size_t(n) : 0;
    uint32_t shown = 0;
    for (unsigned k = 0; k < count && k < 32; ++k) {
        unsigned best = count;
        for (unsigned i = 0; i < count; ++i) {
            if (shown >> i & 1 || !rows[i][1]) continue;
            if (best == count || (longest_first ? rows[i][1] > rows[best][1] : rows[i][5] < rows[best][5])) best = i;
        }
        if (best == count) break;
        shown |= uint32_t(1) << best;
        const LongJob j = LongJob::from(rows[best]);
        char who[33] = "kernel";
        if (j.pid) who[0] = 0, name(j.pid, who, int(sizeof who));
        const int w = print(out + at, bytes - at, "%llu %llu.%llu %llu %u %u %u %u %u %d %s\n", (unsigned long long)(j.given_us / 1000), (unsigned long long)(j.us / 1000),
                            (unsigned long long)(j.us / 100 % 10), (unsigned long long)(j.waited_us / 1000), j.fence, j.parts, j.bytes, j.level, j.exact ? 1u : 0u, j.pid,
                            who[0] ? who : "?");
        if (w > 0) at = at + size_t(w) < bytes ? at + size_t(w) : bytes - 1;
    }
    return at;
}

}  // namespace baldur_gpu_use

void baldur_gpu_use_start();       // registers the sysctl
#endif
