// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test: c++ -std=c++20 -Wall -Wextra -fsanitize=address,undefined -I.. heat_limit.cpp -o /tmp/heat_limit && /tmp/heat_limit
#include <cstdio>
#include <cstdlib>
#include "../HeatLimit.h"
using namespace baldur_load;
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)

struct Life {                                                   // the two big cores
    Heat heat;
    uint32_t level = 26;
    uint32_t at(int t, int times = 1) { while (times--) level = heat.next(1, level, t, {26, 26, false, false}); return level; }
};

int main()
{
    using By = Heat::By;
    {   // the battery: 42 C and 44.5 C, each until it is more than a degree cooler
        Life l;
        l.heat.battery(410); CHECK(l.heat.left() == 100 && l.heat.holds() == By::Nobody);
        l.heat.battery(419); CHECK(l.heat.left() == 100 && l.at(700) == 26);
        l.heat.battery(420); CHECK(l.heat.left() == 78 && l.heat.holds() == By::Nobody && l.at(700) == 20);
        l.heat.battery(410); CHECK(l.heat.left() == 78);
        l.heat.battery(409); CHECK(l.heat.left() == 100 && l.heat.holds() == By::Nobody && l.at(700) == 24 && l.at(700) == 26);
        l.heat.battery(445); CHECK(l.heat.left() == 55 && l.heat.holds() == By::Battery && l.at(700) == 14);
        l.heat.battery(435); CHECK(l.heat.left() == 55 && l.heat.holds() == By::Battery);
        l.heat.battery(434); CHECK(l.heat.left() == 78 && l.heat.holds() == By::Nobody && l.at(700, 9) == 20);
        l.heat.battery(444); CHECK(l.heat.left() == 78);
        l.heat.battery(300); CHECK(l.heat.left() == 100);
    }
    {   // the processors: 93 C, a level for each look that is hotter than the last; the same or cooler: as it is; from 88 C down one more, from 78 C four
        Life l;
        CHECK(l.at(929) == 26 && l.at(930) == 25 && l.at(930) == 25 && l.at(935) == 24 && l.at(934) == 24 && l.at(900, 50) == 24);
        CHECK(l.at(879) == 25 && l.heat.holds() == By::Nobody);
        CHECK(l.at(1000) == 22 && l.at(1000) == 19 && l.at(1000, 9) == 12 && l.at(999, 9) == 12 && l.at(1040) == 1 && l.at(700) == 5);
    }
    {   // a few levels are how it keeps 93 C and hold nobody up; as many as a warm battery takes are a limit, until every one of them is back
        Life l;
        for (int t = 931; l.level > 21; ++t) CHECK(l.heat.holds() == By::Nobody && l.at(t));
        CHECK(l.at(990) == 20 && l.heat.holds() == By::Processors);
        CHECK(l.at(900, 100) == 20 && l.heat.holds() == By::Processors);
        CHECK(l.at(850, 5) == 25 && l.heat.holds() == By::Processors);
        CHECK(l.at(850) == 26 && l.heat.holds() == By::Nobody);
        l.at(1010, 9);
        l.heat.battery(445); CHECK(l.heat.holds() == By::Battery);
        CHECK(l.at(700, 9) == 14);
        l.heat.battery(400); CHECK(l.heat.holds() == By::Processors && l.at(700, 3) == 26 && l.heat.holds() == By::Nobody);
    }
    {   // clocks that are low for another reason (Low Power Mode, the dark) are nobody's heat
        Life l;
        l.level = 8, l.at(600);
        CHECK(l.heat.holds() == By::Nobody);
        l.level = 13, l.at(920);
        CHECK(l.heat.holds() == By::Nobody);
    }
    {   // no answer from the sensors: a third, and nothing asks for more. The light and the start: the highest at once, but not when it is hot
        Life l;
        CHECK(l.at(Heat::kNoTemp) == 8 && l.heat.holds() == By::Processors);
        CHECK(l.heat.next(1, 8, 900, {26, 26, false, true}) == 26 && l.heat.next(1, 8, 930, {26, 26, false, true}) == 8 && l.heat.next(1, 8, 900, {26, 26, true, false}) == 26);
        CHECK(l.heat.next(1, 8, 900, {26, 15, true, false}) == 15 && l.heat.next(1, 26, Heat::kNoTemp, {26, 26, false, true}) == 8);
        l.heat.battery(445); CHECK(l.heat.next(1, 8, 900, {26, 26, false, true}) == 14);
    }
    {   // whatever the temperatures do: never above the ceiling or what the battery leaves, never more at 93 C and above, never 0
        Heat heat;
        uint32_t seed = 7, level[2] = {27, 26};
        for (int n = 0; n < 300000; ++n) {
            seed = seed * 1103515245 + 12345;
            const uint32_t r = seed >> 16, top = n & 1 ? 26 : 27, before = level[n & 1];
            if (r % 16 == 0) heat.battery(380 + int(r / 16 % 90));
            const int t = r % 97 ? 700 + int(r % 400) : Heat::kNoTemp;
            const uint32_t now = level[n & 1] = heat.next(n & 1, before, t, {top, top, false, r % 31 == 0});
            CHECK(now && now <= top && (now <= top * heat.left() / 100 || now <= top / 3) && (t < Heat::kHot || now <= before) && heat.last()[n & 1] == t);
        }
    }
    std::puts("heat_limit: ok");
}
