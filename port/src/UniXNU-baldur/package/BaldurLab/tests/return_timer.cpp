// SPDX-License-Identifier: BSD-2-Clause-Patent
#include <cstdio>
#include <cstdlib>
#include "../ReturnTimer.h"
#define CHECK(...) do if (!(__VA_ARGS__)) {std::printf("FAILED line %d: %s\n", __LINE__, #__VA_ARGS__); std::exit(1);} while (0)

static uint32_t restartsAt(const ReturnTimer &t, uint32_t from, uint32_t to)
{
    for (uint32_t s = from; s < to; ++s) if (t.over(s)) return s;
    return 0;
}
int main()
{
    ReturnTimer none;                                                   // no word: never, and not at second 0 either
    CHECK(restartsAt(none, 0, 100000) == 0 && none.left(0) == 0);

    ReturnTimer start;                                                  // the desktop never comes
    CHECK(start.set(3, ReturnTimer::fromWord(600)));
    CHECK(start.left(3) == 600 && start.left(602) == 1 && restartsAt(start, 3, 5000) == 603);
    CHECK(start.left(700) == 1);                                        // due and not over yet: it does not read as off

    ReturnTimer seen;                                                   // the desktop is there after 40 seconds
    CHECK(seen.set(3, 600) && seen.set(43, 0) && restartsAt(seen, 43, 100000) == 0 && seen.left(43) == 0);
    CHECK(seen.set(5000, 120) && restartsAt(seen, 5000, 6000) == 5120); // a test an hour later
    CHECK(seen.set(5100, 120) && restartsAt(seen, 5100, 6000) == 5220); // it goes well and wants more time

    CHECK(!seen.set(5100, 5) && !seen.set(5100, 90000) && restartsAt(seen, 5100, 6000) == 5220);    // refused, and what was set stays
    CHECK(ReturnTimer::fromWord(0) == 0 && ReturnTimer::fromWord(5) == 60 && ReturnTimer::fromWord(4000000000u) == 7200);
    std::puts("return timer: all passed");
}
