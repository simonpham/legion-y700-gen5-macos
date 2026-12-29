// SPDX-License-Identifier: BSD-2-Clause-Patent
// GpuClock.h: rule 0 is the old rule to the digit, the others keep less and still give a busy GPU all it can have.
//   xcrun clang++ -std=c++20 -Wall -Wextra package/adreno840/tests/gpu_clock.cpp -o /tmp/clock && /tmp/clock
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include "../GpuClock.h"

#define CHECK(ok) do { if (!(ok)) { std::printf("FAILED line %d: %s\n", __LINE__, #ok); std::exit(1); } } while (0)
using namespace baldur_gpu_clock;

// As it stood in IcelandGpuPower.cpp until 2026-12-27 (minBw, gpuDcvsVote, gpuDcvsVoteRaw).
static uint32_t before(const Row &row, const Need &n)
{
    uint32_t least = 3;
    if (!n.hot) {
        if (!n.saving && (n.moving || n.busy >= 30 || n.fast)) least = 11;
        else if (n.moving || (n.saving && n.busy >= 35)) least = 9;
    }
    uint32_t bw = row.usual < least ? least : row.usual;
    if (bw < 3) bw = 3;
    return bw > row.most ? row.most : bw;
}

static void memorySpeed()
{
    constexpr Row kRows[] = {{1, 3}, {2, 3}, {3, 3}, {3, 5}, {5, 7}, {5, 8}, {7, 9}, {9, 10}, {11, 11}};     // 160, 342, 422, 500, 646, 726, 902, 1000, 1200 MHz
    for (const Row &row : kRows)
        for (uint32_t busy = 0; busy <= 100; ++busy)
            for (unsigned bits = 0; bits < 32; ++bits) {
                const Need n = {busy, !!(bits & 1), !!(bits & 2), !!(bits & 4), !!(bits & 8), !!(bits & 16)};
                CHECK(memory(rule(0), row, n).level == before(row, n));
                for (uint32_t r : {0u, 1u, 2u}) {
                    const uint32_t level = memory(rule(r), row, n).level;
                    CHECK(level >= 3 && level <= row.most && level <= before(row, n));      // never more than it was, never too little for the panel
                    if (n.hot) CHECK(level == before(row, n) && !memory(rule(r), row, n).full);
                }
            }
    // Nothing is shown: the panel's share is not asked for, the work's is as before, and there is always some.
    for (const Row &row : kRows)
        for (uint32_t busy = 0; busy <= 100; ++busy)
            for (unsigned bits = 0; bits < 32; ++bits)
                for (uint32_t r : {0u, 1u, 2u}) {
                    Need n = {busy, !!(bits & 1), !!(bits & 2), !!(bits & 4), !!(bits & 8), !!(bits & 16)};
                    const Memory lit = memory(rule(r), row, n);
                    n.dark = true;
                    const Memory dark = memory(rule(r), row, n);
                    CHECK(dark.full == lit.full && dark.level >= 1 && dark.level >= row.usual && (lit.level > 3 ? dark.level == lit.level : dark.level <= 3));
                }
    CHECK(memory(rule(0), kRows[0], {0, false, false, false, false, false, true}).level == 1);
    CHECK(memory(rule(0), kRows[0], {0, false, false, false, false, false, false}).level == 3);
    constexpr Row k902 = {7, 9};
    CHECK(memory(rule(0), k902, {1, true, true, false, false, false}).level == 9);           // a blinking cursor, and the memory at the most
    for (uint32_t r : {1u, 2u}) {
        const Rule &lower = rule(r);
        CHECK(memory(lower, k902, {1, true, true, false, false, false}).level == 7);         // now the vendor's own number
        CHECK(memory(lower, k902, {lower.crowded, true, true, false, false, false}).level == 9 && lower.crowded <= lower.comfort);   // work gets all of it
        CHECK(memory(lower, k902, {lower.crowded - 1, true, true, false, false, true}).level == 9);                                  // and keeps it for a while
        CHECK(memory(lower, k902, {lower.relaxed - 1, true, true, false, false, true}).level == 7);
        bool full = false;
        unsigned changes = 0;
        for (unsigned i = 0; i < 100; ++i) {                                                // a load that swings around the limit
            const Memory m = memory(lower, k902, {lower.crowded - 2 + i % 4, true, true, false, false, full});
            changes += m.full != full;
            full = m.full;
        }
        CHECK(changes == 1);
    }
}

// The rule as it stood in the clock's loop until 2026-12-28.
static uint32_t allowedBefore(uint32_t top, const Heat &h, const Levels &l)
{
    const int32_t die = h.gpu > -1000 ? h.gpu : h.processors;
    if (die >= 960 || h.processors >= 980 || h.battery >= 445) top = top > l.least + 2u ? top - 2u : l.least;
    else if (die >= 880 || h.battery >= 425) {
        if (top > l.warm) --top;
        else if (top < l.warm) ++top;
    } else if (die >= 820 || h.battery >= 405) {
        if (top > l.sustained) --top;
        else if (top < l.sustained) ++top;
    } else if (die <= 780 && h.processors < 850 && h.battery < 395 && top < l.top) ++top;
    else if (top < l.warm) ++top;
    return top;
}

static void heat()
{
    const Levels l = {5, 13, 14, 18};
    // with sensors nothing has changed, at every level and on both sides of every limit
    for (uint32_t now = l.least; now <= l.top; ++now)
        for (int32_t gpu : {-1000, 300, 780, 781, 819, 820, 879, 880, 959, 960, 1100})
            for (int32_t processors : {200, 849, 850, 979, 980, 1200})
                for (int32_t battery : {-50, 250, 394, 395, 404, 405, 424, 425, 444, 445, 600})
                    CHECK(allowed(now, {gpu, processors, battery}, l) == allowedBefore(now, {gpu, processors, battery}, l));
    const auto settles = [&](uint32_t now, const Heat &h) {
        for (int n = 0; n < 40; ++n) now = allowed(now, h, l);
        return now;
    };
    CHECK(settles(18, {700, 700, 445}) == 5 && settles(18, {960, 700, 300}) == 5 && settles(18, {700, 980, 300}) == 5);
    CHECK(allowed(18, {700, 700, 445}, l) == 16);                           // that hot: two levels at once
    CHECK(settles(18, {700, 700, 425}) == 13 && settles(5, {880, 700, 300}) == 13 && settles(18, {820, 700, 300}) == 14 && settles(5, {600, 600, 300}) == 18);
    // nobody knows how hot it is: not the highest clock, as it was
    CHECK(allowedBefore(17, {-1000, -1000, 300}, l) == 18);
    CHECK(settles(18, {-1000, -1000, 300}) == 13 && settles(5, {-1000, -1000, 300}) == 13 && settles(18, {-1000, -1000, 445}) == 5);
    CHECK(settles(18, {-1000, 600, 300}) == 18 && settles(18, {600, -1000, 300}) == 18);
}

// debug.baldur_gpu_clock: the 41.1 C of 29 December, at which 1200 MHz were not allowed; below zero; and the longest text fits the driver's 256 bytes.
static void whatIsRead()
{
    char text[256];
    const Levels levels = {1, 11, 14, 18};
    uint32_t top = 18;
    for (int n = 0; n < 10; ++n) top = allowed(top, {776, 791, 411}, levels);
    CHECK(top == levels.sustained);
    tell({902, 902, 1200, 9, 7, 776, 791, 411, 60000, 54120000}, text, sizeof text, std::snprintf);
    CHECK(!std::strcmp(text, "902 MHz, heat allows 902 of 1200; memory level 9; protections 7; GPU 77.6 C, processors 79.1 C, battery 41.1 C; total 60000 ms, 54120000 MHz ms"));
    tell({0, 0, 1200, 0, 0, -1000, -5, 0, 0, 0}, text, sizeof text, std::snprintf);
    CHECK(std::strstr(text, "GPU -100.0 C, processors -0.5 C, battery 0.0 C"));
    CHECK(tell({~0u, ~0u, ~0u, ~0u, ~0u, INT32_MIN + 1, INT32_MIN + 1, INT32_MIN + 1, ~0ull, ~0ull}, text, sizeof text, std::snprintf) < int(sizeof text));
}

int main()
{
    memorySpeed();
    heat();
    const Rule &old = rule(0);
    CHECK(old.floorMHz == 902 && old.fullMemory);
    for (uint64_t mhz : {160, 342, 646, 902, 1200})
        for (uint64_t busy = 0; busy <= 8000000; busy += 100000) {
            const uint64_t hz = mhz * 1000000, before = busy * hz * 2 / 8000000, is = need(old, busy, 8000000, hz);
            CHECK(is <= before && before - is <= 4000);                     // the rounding, in Hz
            const uint32_t percent = uint32_t(busy * 100 / 8000000);
            for (uint64_t steady : {0ull, 15999999ull, 16000000ull}) CHECK(sprints(old, percent, steady) == (percent >= 60 || steady >= 16000000));
        }
    CHECK(need(old, 1, 0, 902000000) == 0);
    for (uint32_t n : {1u, 2u}) {
        const Rule &r = rule(n), &above = rule(n - 1);
        CHECK(r.floorMHz < above.floorMHz && r.comfort > above.comfort && r.sprint > above.sprint && !r.fullMemory);
        CHECK(sprints(r, 100, 0) && !sprints(r, r.sprint - 1, 1000000000));
        // Just under the sprint the search itself asks for more: no load is left at a clock that is too low.
        CHECK(need(r, 80000ull * (r.sprint - 1), 8000000, 646000000) > 646000000);
        CHECK(need(r, 80000ull * r.comfort, 8000000, 646000000) / 1000000 >= 645 && need(r, 80000ull * r.comfort, 8000000, 646000000) <= 646000000);
        CHECK(need(r, 4000000, 8000000, 1200000000) < need(above, 4000000, 8000000, 1200000000));
    }
    CHECK(&rule(3) == &rule(0) && &rule(~0u) == &rule(0));
    whatIsRead();
    std::puts("ok");
}
