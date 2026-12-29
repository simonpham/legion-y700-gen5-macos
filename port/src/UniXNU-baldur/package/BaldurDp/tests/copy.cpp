// SPDX-License-Identifier: BSD-2-Clause-Patent
// BaldurDpCopy.h: a GPU that copies, is busy, comes late, loses a picture or copies it wrongly. Two buffers as the monitor's; what is on the screen is
// always the picture that was handed over last.
#include "../BaldurDpCopy.h"
#include <cstdio>
#include <cstdlib>
#include <initializer_list>
#define CHECK(ok) do { if (!(ok)) { printf("FAILED line %d: %s\n", __LINE__, #ok); exit(1); } } while (0)
using namespace baldur_dp_copy;

struct Gpu {
    uint64_t now = 0, end = 0, takes = 800;
    int picture = 0, buffer[2] = {}, into = 0, under = 0, underInto = 0, answers = 0;     // under: the picture being copied
    bool lose = false, wrong = false;
    unsigned looked = 0, gave = 0;
    void run() { if (under && now >= end) { buffer[underInto] = lose ? buffer[underInto] : wrong ? -under : under; under = 0; } }
    int state() { run(); return under ? 0 : lose ? -1 : 1; }
    int give()
    {
        CHECK(state() != 0);
        if (answers) return answers;
        ++gave, under = picture, underInto = into, end = now + takes;
        return 0;
    }
    int wait(uint32_t us)
    {
        if (under && end <= now + us) now = end > now ? end : now;
        else if (under) now += us;
        return state();
    }
    bool right() { ++looked; return buffer[into] == picture; }
};

static State state;
static unsigned byProcessors, notShown;
static void picture(Gpu &g, What what = kRows)                      // as BaldurDpDisplay::present()
{
    ++g.picture;
    const Did did = byGpu(g, state, what);
    if (did == kNobody) { ++notShown; return; }
    CHECK(!g.under);                                                // whoever drew: nothing can come on top any more
    if (did == kProcessors) ++byProcessors, g.buffer[g.into] = g.picture;
    CHECK(g.buffer[g.into] == g.picture);
    g.into ^= 1, g.now += 16667;
}

int main()
{
    auto fresh = [] { state = {}, byProcessors = notShown = 0; return Gpu{}; };
    Gpu g = fresh();
    for (int i = 0; i < 1000; ++i) picture(g);
    CHECK(!byProcessors && state.pictures == 1000 && g.looked == 16 + 15);          // the first 16, and 64, 128, .. 960
    for (int i = 0; i < 10; ++i) picture(g, kNot);
    CHECK(byProcessors == 10 && g.gave == 1000);
    puts("ok  1000 pictures, then switched off");

    g = fresh();
    for (int i = 0; i < 9; ++i) g.answers = i % 3 == 1, picture(g);
    CHECK(byProcessors == 3 && state.busy == 3 && !state.off);
    g.answers = -1;
    for (int i = 0; i < 5; ++i) picture(g);
    CHECK(state.off && byProcessors == 8 && g.gave == 6);
    puts("ok  busy, and one that does not take pictures at all");

    g = fresh();
    for (int i = 0; i < 40; ++i) g.lose = i == 20, picture(g);
    CHECK(byProcessors == 1 && state.losts == 1 && !state.off && state.pictures == 39);
    g.wrong = true;                                                 // found at the next one that is looked at, and never used again
    for (int i = 0; i < 24; ++i) ++g.picture, (void)byGpu(g, state, kRows), g.now += 16667;
    CHECK(!state.off);
    ++g.picture;
    CHECK(byGpu(g, state, kRows) == kProcessors || state.pictures == 64);
    ++g.picture;
    CHECK(byGpu(g, state, kRows) == kProcessors && state.off);
    puts("ok  a lost picture, a wrong one");

    // Late: a hang of 9 s. Nobody draws until its end has been seen, also when the switch is turned off meanwhile.
    for (What what : {kRows, kNot, kPacked}) {
        g = fresh();
        for (int i = 0; i < 20; ++i) picture(g);
        g.takes = 9000000;
        picture(g);
        CHECK(notShown == 1 && state.late && state.lates == 1);
        g.takes = 800;
        picture(g, what);
        CHECK(notShown == 2 && state.late);
        picture(g, what);
        CHECK(notShown == 2 && !state.late && byProcessors == (what == kNot));
        for (int i = 0; i < 20; ++i) picture(g, what);
        CHECK(notShown == 2);
    }
    puts("ok  a copy that comes 9 s late lands on nothing newer");

    // Compressed: never looked at, and the GPU gets the next one whatever happened, also when plain ones are not its any more.
    g = fresh();
    for (int i = 0; i < 100; ++i) g.answers = i % 10 == 3 ? -1 : i % 10 == 6 ? 1 : 0, g.lose = i == 50, picture(g, kPacked);
    CHECK(byProcessors == 21 && !state.off && state.packed == 79 && state.busy == 10 && state.losts == 1 && !state.pictures && !g.looked);
    g.lose = false, g.answers = -1;
    picture(g);
    CHECK(state.off);
    g.answers = 0;
    for (int i = 0; i < 20; ++i) picture(g, i % 2 ? kRows : kPacked);
    CHECK(state.packed == 89 && !state.pictures && byProcessors == 21 + 1 + 10);
    puts("ok  compressed ones");
}
