// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "TouchCharger.h"
#include <cstdio>
#include <cstdlib>
#define CHECK(x) do { if (!(x)) { std::printf("FAIL line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)
using baldur_touch::Charger;

int main()
{
    Charger c;
    uint64_t ms = 5;                                                    // the first second counts as well
    for (int n = 0; n < 50; ++n) CHECK(!c.next(-1, ms += 100));         // the battery's driver has not said anything yet
    CHECK(c.known() == -1);

    // Told once, however often it is asked; and again at each change.
    CHECK(c.next(1, ms) == 0x53);
    c.taken();
    CHECK(c.known() == 1);
    for (int n = 0; n < 50; ++n) CHECK(!c.next(1, ms += 100));
    CHECK(!c.next(-1, ms));                                             // not known for a moment: nothing new
    CHECK(c.next(0, ms) == 0x51);
    c.taken();
    CHECK(c.known() == 0 && !c.next(0, ms += 5000));

    // Its firmware is given to it again after each sleep of the panel: it knows nothing, whichever it was.
    c.loaded();
    CHECK(c.known() == -1 && c.next(0, ms) == 0x51);
    c.taken();
    CHECK(c.next(1, ms) == 0x53);
    c.taken();
    c.loaded();
    CHECK(c.next(1, ms) == 0x53);
    c.taken();

    // One that does not take it is asked three times, a second apart, then left alone until something changes.
    unsigned asked = 0;
    const uint64_t from = ms;
    uint64_t last = 0;
    for (; ms < from + 20000; ms += 10)
        if (c.next(0, ms)) {
            CHECK(!asked || ms - last >= Charger::kPauseMs);
            ++asked, last = ms;
        }
    CHECK(asked == Charger::kTries && c.givenUp() && c.known() == 1);
    CHECK(!c.next(1, ms) && !c.givenUp());                              // back where it was: it still knows that one
    CHECK(c.next(0, ms) == 0x51);
    CHECK(c.next(1, ms) == 0);
    CHECK(c.next(0, ms) == 0x51);
    c.taken();
    for (unsigned n = 0; n < Charger::kTries; ++n) CHECK(c.next(1, ms += 2000) == 0x53);
    CHECK(!c.next(1, ms += 2000) && c.givenUp());
    CHECK(c.next(0, ms) == 0 && c.next(1, ms) == 0x53 && !c.next(1, ms) && c.next(1, ms += 2000) == 0x53 && c.next(1, ms += 2000) == 0x53);
    c.taken();
    CHECK(c.known() == 1 && !c.givenUp() && !c.next(1, ms += 2000));    // taken the third time
    c.loaded();
    CHECK(c.next(1, ms) == 0x53);                                       // a fresh firmware is a fresh chance
    std::puts("touch charger: all right");
}
