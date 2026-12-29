// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of the shut-down at an empty battery (BaldurEmpty.h).
#include <cstdio>
#include <cstdlib>
#include "../BaldurEmpty.h"
#define CHECK(...) do if (!(__VA_ARGS__)) {std::printf("FAILED line %d: %s\n", __LINE__, #__VA_ARGS__); std::exit(1);} while (0)
using namespace baldur_empty;

int main()
{
    // From 5 % down to 0, a percent in ten minutes, read every 20 s: once, a minute after 1 % came.
    Empty e;
    unsigned times = 0;
    uint64_t at = 0;
    for (uint64_t ms = 0; ms < 3600000; ms += 20000) {
        const int32_t percent = ms > 3000000 ? 0 : 5 - int32_t(ms / 600000);
        if (e.reading(true, false, percent, -350, kAt, ms, 2)) ++times, at = ms;
    }
    CHECK(times == 1 && at == 4 * 600000 + kForMs);

    // One or two readings that are wrong, a charger, a charge that is not known: nothing.
    Empty odd;
    for (uint64_t n = 0; n < 1000; ++n) CHECK(!odd.reading(true, false, n % 4 == 0 || n % 4 == 1 ? 0 : 60, -350, kAt, n * 20000, 2));
    for (uint64_t n = 0; n < 1000; ++n) CHECK(!odd.reading(true, true, 0, -350, kAt, n * 20000, 2));
    for (uint64_t n = 0; n < 1000; ++n) CHECK(!odd.reading(true, false, 0, 900, kAt, n * 20000, 2));           // it charges, whatever the port says
    for (uint64_t n = 0; n < 1000; ++n) CHECK(!odd.reading(false, false, 0, -350, kAt, n * 20000, 2));
    for (uint64_t n = 0; n < 1000; ++n) CHECK(!odd.reading(true, false, -1, -350, kAt, n * 20000, 2));

    // Readings that come fast (somebody measures) do not make the minute shorter; a charger in between starts it anew.
    Empty fast;
    for (uint64_t ms = 0; ms < kForMs; ms += 1000) CHECK(!fast.reading(true, false, 1, -350, kAt, ms, 2));
    CHECK(!fast.reading(true, true, 1, 2000, kAt, kForMs, 2));
    for (uint64_t ms = kForMs + 1000; ms < 2 * kForMs + 1000; ms += 1000) CHECK(!fast.reading(true, false, 1, -350, kAt, ms, 2));
    CHECK(fast.reading(true, false, 1, -350, kAt, 2 * kForMs + 1000, 2) && !fast.reading(true, false, 1, -350, kAt, 2 * kForMs + 2000, 2));

    // The test on the tablet: a higher mark.
    Empty test;
    CHECK(!test.reading(true, false, 85, -350, 90, 0, 2) && !test.reading(true, false, 85, -350, 90, 30000, 2) && test.reading(true, false, 85, -350, 90, 60000, 2));

    // Switched on only when it is already empty (debug.baldur_empty): nothing, then a line, then the end. Each once.
    Empty late;
    unsigned said = 0, ended = 0;
    for (uint64_t ms = 0; ms < 600000; ms += 20000) CHECK(!late.reading(true, false, 1, -350, kAt, ms, 0));
    for (uint64_t ms = 600000; ms < 1200000; ms += 20000) said += late.reading(true, false, 1, -350, kAt, ms, 1);
    for (uint64_t ms = 1200000; ms < 1800000; ms += 20000) ended += late.reading(true, false, 1, -350, kAt, ms, 2);
    CHECK(said == 1 && ended == 1);

    // The shut-down does not begin: once a minute again, not every 20 s.
    Empty stuck;
    unsigned tries = 0;
    for (uint64_t ms = 0; ms <= 600000; ms += 20000)
        if (stuck.reading(true, false, 1, -350, kAt, ms, 2)) ++tries, stuck.refused(ms);
    CHECK(tries == 10);
    std::puts("empty battery: all passed");
}
