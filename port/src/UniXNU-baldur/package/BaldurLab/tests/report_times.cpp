// SPDX-License-Identifier: BSD-2-Clause-Patent
#include <cstdio>
#include <cstdlib>
#include "../ReportTimes.h"
#define CHECK(...) do if (!(__VA_ARGS__)) {std::printf("FAILED line %d: %s\n", __LINE__, #__VA_ARGS__); std::exit(1);} while (0)

static unsigned count(ReportTimes &t, uint32_t from, uint32_t to, bool lit, bool room = true)
{
    unsigned n = 0;
    for (uint32_t s = from; s < to; s += 5) n += t.due(s, lit, room);
    return n;
}
int main()
{
    ReportTimes day;
    CHECK(count(day, 0, 150, true) == 0 && count(day, 150, 155, true) == 1);
    CHECK(count(day, 155, 3750, true) == 5);                    // an hour of use
    CHECK(count(day, 3750, 32550, false) == 0);                 // a night in the dark
    CHECK(count(day, 32550, 32560, true) == 1 && count(day, 32560, 33100, true) == 0);      // the morning: one, not all that were left out
    CHECK(count(day, 33200, 90000, true, false) == 0);          // no room any more

    ReportTimes dark;                                           // a start on a dark screen
    CHECK(count(dark, 0, 7200, false) == 1);
    ReportTimes never(0);
    CHECK(count(never, 0, 7200, true) == 0);
    std::puts("report times: all passed");
}
