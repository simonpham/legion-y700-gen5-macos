// SPDX-License-Identifier: BSD-2-Clause-Patent
// JobTimes.h: a GPU with a clock of its own, jobs that wait for each other, and a processor that hears of their ends late.
#include <cstdio>
#include <cstdlib>
#include <random>
#include "../JobTimes.h"
#define CHECK(ok) do { if (!(ok)) { std::printf("FAILED line %d: %s\n", __LINE__, #ok); std::exit(1); } } while (0)
using namespace baldur_job_times;

int main()
{
    static Table t;
    std::mt19937 dice(7);
    const auto roll = [&](int from, int to) {return from + int(dice() % unsigned(to - from + 1));};
    double now = 5e6, free = 0, started = 4.2e6;                      // us; `started`: when the GPU's clock began
    uint64_t b, e;
    double worst = 0, worstOf[3] = {};
    uint32_t fence = 0;
    for (int run = 0; run < 3; ++run) {
        for (int i = 0; i < 3000; ++i) {
            const double given = now, begin = (given > free ? given : free) + roll(2, 30), length = roll(0, 9) ? roll(20, 4000) : roll(8000, 60000), end = begin + length;
            const double seen = end + (roll(0, 4) ? roll(4, 90) : roll(90, 3000));
            free = end;
            ++fence;
            t.note(fence, 100 + fence % 3, true, uint64_t((begin - started) * 19.2), uint64_t((end - started) * 19.2), uint64_t(given), uint64_t(seen), 0);
            CHECK(t.read(fence, fence, 100 + fence % 3, &b, &e));
            CHECK(b >= uint64_t(given) * 1000 && e <= uint64_t(seen + 1) * 1000 && b < e);                  // never before it was given, never after its end was seen
            CHECK(double(e - b) > length * 1000 - 200 && double(e - b) < length * 1000 + 200);              // its own length, whatever it had to wait
            const double off = (double(b) / 1000 - begin);
            CHECK(off > -2);
            if (i >= 100 && off > worst) worst = off;
            now += roll(0, 3) ? roll(10, 3000) : 20000;
        }
        worstOf[run] = worst, worst = 0;
        now = free + 9e6, started = now - (run ? 5000 : 0);           // a deep rest: the GPU's clock begins anew
    }
    std::printf("job times: begin found within %.0f, %.0f and %.0f us\n", worstOf[0], worstOf[1], worstOf[2]);
    CHECK(worstOf[0] < 12 && worstOf[1] < 12 && worstOf[2] < 12);

    // One command buffer in three jobs: from the first one's begin to the last one's end. Another program's jobs are its own business.
    const uint32_t mine = fence - fence % 3;
    uint64_t b1, e1, b2, e2;
    CHECK(t.read(mine - 6, mine - 6, 100, &b1, &e1) && t.read(mine, mine, 100, &b2, &e2) && t.read(mine - 6, mine, 100, &b, &e) && b == b1 && e == e2);
    CHECK(!t.read(mine, mine - 6, 100, &b, &e) && !t.read(mine, mine, 101, &b, &e) && !t.read(mine - 1, mine, 100, &b, &e));
    CHECK(!t.read(0, 0, 100, &b, &e) && !t.read(fence + 1, fence + 1, 100 + (fence + 1) % 3, &b, &e));
    CHECK(!t.read(mine - Table::Rows, mine - Table::Rows, 100 + (mine - Table::Rows) % 3, &b, &e));                    // its place has gone to a newer one

    // Without stamps, or with those of another job: told from the end of the one before, as the driver has always done.
    t.note(++fence, 5, false, 0, 0, 1000, 9000, 700);
    CHECK(t.read(fence, fence, 5, &b, &e) && b == 8300000 && e == 9000000);
    t.note(++fence, 5, true, 900, 800, 1000, 9000, 700);
    CHECK(t.read(fence, fence, 5, &b, &e) && b == 8300000 && e == 9000000);
    t.note(++fence, 5, true, 0, 0, 1000, 9000, 700);                   // never written
    CHECK(t.read(fence, fence, 5, &b, &e) && b == 8300000 && e == 9000000);
    t.note(++fence, 5, true, 0, kMostTicks, 1000, 9000, 9900);
    CHECK(t.read(fence, fence, 5, &b, &e) && b == 0 && e == 9000000);
    std::puts("job times: all right");
}
