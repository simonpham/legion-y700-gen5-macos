// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of the charge limit's rules (BaldurCharge.h) against a small model of the charger firmware.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include "../BaldurCharge.h"
#define CHECK(...) do if (!(__VA_ARGS__)) {std::printf("FAILED line %d: %s\n", __LINE__, #__VA_ARGS__); std::exit(1);} while (0)
using namespace baldur_charge;

struct Firmware {
    int32_t enabled = 0, start = 0, end = 100;
    bool refuses = false, unknown = false;
    bool answer(const Request &r, int32_t *value)
    {
        if (unknown) return false;
        if (r.opcode == kOpGet) {
            *value = r.word[1] == kIdEnable ? enabled : r.word[1] == kIdStart ? start : end;
            return true;
        }
        if (refuses) return false;
        if (r.opcode == kOpLimit) end = int32_t(r.word[1]), start = end - int32_t(r.word[2]);
        else if (r.word[1] == kIdEnable) enabled = int32_t(r.word[2]);
        return true;
    }
};
struct Run {
    Firmware fw;
    Limiter l;
    uint64_t ms = 60000;
    unsigned events[16] = {};
    Run() {l.now = {}; }
    unsigned count(Event e) const {return events[unsigned(e)];}
    void minutes(double n)                                          // the battery driver's loop, five times a second
    {
        for (const uint64_t end = ms + uint64_t(n * 60000); ms < end; ms += 200) {
            Request r;
            int32_t value = 0;
            if (!l.next(ms, true, &r)) continue;
            const bool ok = fw.answer(r, &value);
            ++events[unsigned(l.answered(ok, value, ms))];
        }
    }
};

int main()
{
    Run good;
    good.l.asked = 80;
    good.minutes(1);
    CHECK(good.fw.enabled == 1 && good.fw.end == 80 && good.l.told == 80 && good.count(Event::Applied) == 1);
    good.l.asked = 0;
    good.minutes(1);
    CHECK(good.fw.end == 100 && !good.fw.enabled && good.l.told == 0);

    // A firmware that says no for two minutes: given up after three tries, normal charging meanwhile, and half an hour later the wish counts again.
    Run moody;
    moody.minutes(1);
    moody.fw.refuses = true;
    moody.l.asked = 80;
    moody.minutes(2);
    CHECK(moody.count(Event::GivenUp) == 1 && moody.count(Event::Failed) >= 2 && moody.l.want() == 0 && !moody.l.told);
    moody.fw.refuses = false;
    moody.minutes(20);
    CHECK(!moody.fw.enabled && moody.count(Event::Applied) == 0);
    moody.l.asked = 90;                                             // another wish is tried at once
    moody.minutes(1);
    CHECK(moody.fw.end == 90 && moody.l.told == 90);
    moody.l.asked = 80;
    moody.minutes(1);
    CHECK(moody.fw.end == 80 && moody.l.told == 80 && moody.fw.enabled == 1);

    Run late;
    late.minutes(1);
    late.fw.refuses = true;
    late.l.asked = 80;
    late.minutes(2);
    CHECK(late.count(Event::GivenUp) == 1);
    late.fw.refuses = false;
    late.minutes(35);
    CHECK(late.fw.end == 80 && late.fw.enabled == 1 && late.l.told == 80 && late.count(Event::Applied) == 1);

    Run never;                                                      // says no for a day: a few messages every half hour, no flood
    never.minutes(1);
    never.fw.refuses = true;
    never.l.asked = 80;
    never.minutes(24 * 60);
    CHECK(never.count(Event::GivenUp) >= 40 && never.count(Event::GivenUp) <= 48 && never.count(Event::Failed) < 200);

    Run without;                                                    // a firmware that knows no limit: asked three times, never again
    without.fw.unknown = true;
    without.l.asked = 80;
    without.minutes(120);
    CHECK(without.l.unsupported && without.count(Event::NoLimitHere) == 1);
    std::puts("charge limit: all passed");
}
