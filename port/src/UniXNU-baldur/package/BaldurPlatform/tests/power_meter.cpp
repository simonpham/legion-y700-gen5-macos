// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "../PowerMeter.h"
#include <cstdio>
#include <cstring>
using namespace baldur_meter;
static unsigned checks, bad;
#define CHECK(what) (++checks, (what) ? (void)0 : (void)(++bad, printf("line %d: %s\n", __LINE__, #what)))
int main()
{
    uint8_t c[kConfigBytes] = {}, before[kDataBytes] = {}, after[kDataBytes] = {};
    c[4] = 0x40, c[5] = 0x01, c[6] = 0x04, c[7] = 3;            // 320 ticks of 32 kHz, eight times: 80 ms; 6.4 mW
    c[8] = 0x81, c[9] = 0x9b, c[10] = 0x08;                     // chip 1, peripheral 9b
    c[11] = 0x83, c[12] = 0xa1, c[13] = 0x00;                   // half switched on is off
    c[8 + 3 * 22] = 0x9f, c[9 + 3 * 22] = 0x77, c[10 + 3 * 22] = 0xff;
    const Setup s = setup(c);
    CHECK(s.period_ms == 80 && s.unit_uw == 6400);
    CHECK(s.channel[0].on && s.channel[0].regulator == 0x19b && !s.channel[1].on && s.channel[22].on && s.channel[22].regulator == 0x1f77);
    c[6] = 0x09;
    CHECK(setup(c).period_ms == 320u * 8 * 1000 / 10 && setup(c).unit_uw == 800);
    c[3] = 1;
    CHECK(setup(c).unit_uw == 6400);
    after[8] = 100, after[8 + 5 * 22 + 4] = 1, before[8 + 5 * 22] = 0xff;
    CHECK(sum(after, 0) == 100 && sum(after, 22) == 1ull << 32 && sum(before, 22) == 0xff);
    CHECK(mean(sum(before, 0), sum(after, 0), s, 8000) == 6400);        // one count a sample
    CHECK(mean(5, 4, s, 8000) == -1 && mean(4, 5, s, 79) == -1);
    CHECK(mean(0, 1ull << 39, s, 80000) > 0);
    CHECK(!strcmp(supply(0x600 | (0x9b + 3 * 4)), "cx") && !strcmp(supply(0x300 | (0x9b + 3 * 6)), "mmcx") && !supply(0x6b6));
    static_assert(8 + 5 * 23 + kFirst <= kTrigger);
    printf("power_meter: %u checks, %u bad\n", checks, bad);
    return bad != 0;
}
