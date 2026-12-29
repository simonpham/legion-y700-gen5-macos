// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of BaldurOnBattery.h against a firmware that remembers what it was told, also over a restart of macOS.
//   c++ -std=c++20 -Wall -Wextra -Werror on_battery.cpp -o t && ./t
#include <cstdio>
#include "../BaldurOnBattery.h"
using namespace baldur_on_battery;

static int gFail;
static void check(bool ok, const char *what) { if (!ok) std::printf("FAIL: %s\n", what), ++gFail; }
struct Firmware {
    int held = 0, deaf = 0, messages = 0;               // deaf: so many messages stay without an answer, though they are obeyed
    bool knows = true;
    Event step(Keeper &k, uint64_t ms)
    {
        Request r;
        if (!k.next(ms, &r)) return Event::None;
        ++messages;
        if (!knows) return k.answered(false, 0, ms);
        if (r.opcode == kOpSet) held = int(r.word[2]);
        if (deaf) return --deaf, k.answered(false, 0, ms);
        return k.answered(true, held, ms);
    }
    // so many seconds, four looks in each
    void run(Keeper &k, uint64_t &ms, unsigned seconds) { for (unsigned n = 0; n < 4 * seconds; ++n) ms += 250, (void)step(k, ms); }
};

int main()
{
    uint64_t ms = 100000;
    {   // the ordinary measurement
        Firmware f; Keeper k; k.reading(80);
        f.run(k, ms, 1);
        check(f.held == 0 && f.messages == 1, "without a wish it only asks, once");
        check(k.ask(60, ms), "a minute is allowed");
        f.run(k, ms, 2);
        check(f.held == 1 && k.told() && k.left(ms) == 58, "held off");
        f.run(k, ms, 57);
        check(f.held == 1, "still");
        f.run(k, ms, 2);
        check(f.held == 0 && !k.told() && !k.left(ms), "over by itself");
        f.run(k, ms, 60);
        check(f.messages == 3, "and quiet afterwards");
    }
    {   // the battery's limits
        Firmware f; Keeper k;
        check(!k.ask(60, ms), "not with an unknown charge");
        k.reading(29);
        check(!k.ask(60, ms), "not with 29 %");
        k.reading(31);
        check(!k.ask(kLongest + 1, ms) && k.ask(kLongest, ms), "not for ever");
        f.run(k, ms, 2);
        k.reading(29);
        f.run(k, ms, 1);
        check(f.held == 0, "29 % ends it");
        k.reading(35);
        f.run(k, ms, 5);
        check(f.held == 0, "and more charge does not bring it back");
    }
    {   // macOS restarted or hung in between: the firmware still holds
        Firmware f; f.held = 1; Keeper k; k.reading(12);
        f.run(k, ms, 1);
        check(f.held == 0, "a hold that nobody remembers is taken back, whatever the charge");
        k.ask(0, ms);
        k.reading(80), check(k.ask(100, ms), "again"), f.run(k, ms, 1);
        k.restart();
        f.run(k, ms, 5);
        check(f.held == 1, "a new channel in the middle: goes on");
        f.run(k, ms, 100);
        check(f.held == 0, "and ends in time");
    }
    {   // answers that get lost
        Firmware f; Keeper k; k.reading(80); f.run(k, ms, 1);
        f.deaf = 3, k.ask(60, ms);
        f.run(k, ms, 20);
        check(f.held == 0 && !k.told(), "obeyed but not answered: given back until that is confirmed");
        k.ask(30, ms), f.run(k, ms, 29), f.deaf = 2, f.run(k, ms, 12);
        check(f.held == 0 && k.is == 0, "the end not answered: tried again");
    }
    {
        Firmware f; f.knows = false; Keeper k; k.reading(80);
        f.run(k, ms, 60);
        check(k.unsupported && f.messages == 3 && !k.ask(60, ms), "a firmware without it is left alone");
    }
    std::puts(gFail ? "on_battery: FAILED" : "on_battery: ok");
    return gFail != 0;
}
