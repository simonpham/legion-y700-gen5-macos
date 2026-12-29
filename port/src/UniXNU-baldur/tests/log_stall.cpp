// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of when a silent log writer means a hang (package/LogStall.h).
#include <cstdio>
#include <cstdlib>
#include "../package/LogStall.h"
#define CHECK(...) do if (!(__VA_ARGS__)) {std::printf("FAILED line %d: %s\n", __LINE__, #__VA_ARGS__); std::exit(1);} while (0)

int main()
{
    LogStall works(5);
    for (uint32_t second = 0; second < 1000; ++second) CHECK(!works.look(6 + second / 15, 0));          // a round every 15 s

    LogStall hangs(5);
    unsigned after = 0;
    while (!hangs.look(5, 0)) ++after;
    CHECK(after + 1 == LogStall::kSeconds);

    // The dark tablet's writer sleeps 10 s, then its command is lost: 10 s more until that is noticed, half a minute of repairs, some seconds until its round
    // is over. With a second here and there for busy processors.
    LogStall repaired(5);
    for (unsigned second = 0; second < 60; ++second) CHECK(!repaired.look(5, second < 24 ? 0 : second < 54 ? 1 : 2));
    CHECK(!repaired.look(6, 2));

    // One command that is lost again and again and taken back in milliseconds each time: no look falls into a repair, only their number grows.
    LogStall quick(5);
    for (unsigned second = 0; second < 200; ++second) CHECK(!quick.look(5, second < 24 ? 0 : 2 * ((second - 14) / 10)));

    LogStall broken(5);                                             // repaired, and it still says nothing: that is a hang
    for (unsigned second = 0; second < 30; ++second) CHECK(!broken.look(5, 1));
    for (after = 0; !broken.look(5, 2);) ++after;
    CHECK(after == LogStall::kSeconds);                             // the look that sees the end of the repair does not count
    std::puts("log stall: all passed");
}
