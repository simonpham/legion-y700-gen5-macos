// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test: c++ -std=c++17 -Wall -Wextra -fsanitize=address,undefined -I.. load_policy.cpp -o /tmp/load_policy && /tmp/load_policy
#include <cstdio>
#include <cstdlib>
#include <initializer_list>
#include "../LoadPolicy.h"
using namespace baldur_load;
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)

// A cluster whose busiest core has so many MHz of work to do per second.
struct Life {
    unsigned cluster;
    uint32_t top, level;
    Governor governor;
    uint32_t step(uint32_t work, uint32_t limit, bool lit = true, bool touched = false, bool moving = false)
    {
        const uint32_t mhz = kShape[cluster].mhz(level);
        const uint32_t busy = work >= mhz ? 1000 : work * 1000 / mhz;
        return level = governor.next(kShape[cluster], level, {top, limit, busy, lit, touched, moving});
    }
};

int main()
{
    // the line is not above the measured clocks, and level() undoes mhz()
    const struct { unsigned cluster; uint32_t level, mhz; } seen[] = {{0, 9, 1440}, {0, 21, 2899}, {0, 27, 3628}, {1, 8, 1745}, {1, 16, 3126}, {1, 20, 3853}, {1, 26, 4386}};
    for (const auto &s : seen) CHECK(kShape[s.cluster].mhz(s.level) <= s.mhz);
    for (unsigned c = 0; c < 2; ++c)
        for (uint32_t l = 1; l <= 27; ++l) CHECK(kShape[c].level(kShape[c].mhz(l)) == l);

    CHECK(busyOf(0, 0, 100) == 1000 && busyOf(0, 100, 100) == 0 && busyOf(0, 130, 100) == 0 && busyOf(50, 20, 100) == 1000 && busyOf(0, 25, 100) == 750 && busyOf(0, 1, 0) == 0);

    // nothing to do: down after the patience, to the least level, and not below
    Life a{0, 27, 27, {}};
    for (uint32_t n = 1; n < kPatience; ++n) CHECK(a.step(0, 27) == 27);
    CHECK(a.step(0, 27) == 8);
    for (int n = 0; n < 50; ++n) CHECK(a.step(0, 27) == 8);
    // a lot to do: at the top with the next look, although the first look cannot say how much
    CHECK(a.step(3000, 27) == 27);
    // a steady load settles where it leaves room, and stays there
    for (int n = 0; n < 60; ++n) a.step(1500, 27);
    const uint32_t settled = a.level;
    CHECK(settled > 8 && settled < 20 && 1500 * 1000 / kShape[0].mhz(settled) <= kComfort + 40);
    for (int n = 0; n < 60; ++n) CHECK(a.step(1500, 27) == settled);
    // one quiet look in a busy time changes nothing
    a.step(0, 27);
    CHECK(a.level == settled && a.step(1500, 27) == settled);

    // a finger: high at once and for as long as it counts; pictures that move: in the middle
    Life b{1, 26, 7, {}};
    CHECK(b.step(0, 26, true, true) == 20);
    for (int n = 0; n < 20; ++n) CHECK(b.step(0, 26, true, true) == 20);
    for (int n = 0; n < 20; ++n) b.step(0, 26, true, false, true);
    CHECK(b.level == 15);
    for (int n = 0; n < 20; ++n) b.step(0, 26, false);
    CHECK(b.level == 5);

    // temperature wins over everything, at once
    CHECK(b.step(9000, 26) == 26 && b.step(9000, 11) == 11 && b.step(9000, 11, true, true) == 11 && b.step(9000, 0) == 1);
    // no load, limit or level leaves the range
    for (uint32_t limit = 0; limit <= 27; ++limit)
        for (uint32_t work = 0; work < 5000; work += 97)
            for (int bits = 0; bits < 8; ++bits) {
                Life c{0, 27, 1 + work % 27, {}};
                for (int n = 0; n < 7; ++n) {
                    const uint32_t level = c.step(work, limit, bits & 1, bits & 2, bits & 4);
                    CHECK(level >= 1 && level <= (limit ? limit : 1));
                }
            }
    {   // work nobody waits for: a core full of it gets the low clock, however long it lasts; the same work for somebody gets the top
        const auto level = [](unsigned c, uint32_t busy, uint32_t waited, uint32_t from, int looks = 12) {
            Governor g;
            uint32_t l = from;
            for (int n = 0; n < looks; ++n) l = g.next(kShape[c], l, {27, 27, busy, true, false, false, false, 0, 0, waited});
            return l;
        };
        CHECK(level(0, 1000, 0, 8) == 9 && level(0, 1000, 0, 27) == 9 && level(1, 1000, 0, 8) == 8);      // big cores: the floor of a lit screen is above it
        CHECK(level(0, 1000, 1000, 8) == 27 && level(0, 1000, ~0u, 8) == 27);
        CHECK(level(0, 1000, 950, 9) == 27);                                                // somebody waits for nearly all of it
        CHECK(level(0, 1000, 300, 9) == 9);                                                 // a little in front of it: the low clock is enough for that
        uint32_t l = 9;                                                                     // half a small core at 2.9 GHz for somebody, the rest is background
        Governor g;
        for (int n = 0; n < 40; ++n) { const uint32_t waited = 1450 * 1000 / kShape[0].mhz(l); l = g.next(kShape[0], l, {27, 27, 1000, true, false, false, false, 0, 0, waited > 1000 ? 1000 : waited}); }
        CHECK(kShape[0].mhz(l) * kComfort / 1000 >= 1400 && l < 20);
        CHECK(level(0, 200, 100, 8) == 8 && level(0, 200, 300, 8) == 8);                    // little to do: as always
        Governor hot;
        CHECK(hot.next(kShape[0], 27, {27, 5, 1000, true, false, false, false, 0, 0, 0}) == 5);   // the temperature comes first
        CHECK(shareOf(10, 40, 60) == 500 && shareOf(40, 10, 60) == 0 && shareOf(0, 90, 60) == 1000 && shareOf(0, 5, 0) == 0);
        CHECK(waitedOf(900, 300) == 600 && waitedOf(300, 320) == 0);
    }
    {   // the floors: 1 keeps less, 2 hardly anything; a busy core is still served
        Look still{27, 27, 50, true, false, false};
        CHECK(baldur_load::least(still) == 27 * 30 / 100);
        still.floors = 1;
        CHECK(baldur_load::least(still) == 27 * 15 / 100);
        still.floors = 2;
        CHECK(baldur_load::least(still) == 1);
        Look moving{27, 27, 50, true, false, true};
        moving.floors = 1;
        CHECK(baldur_load::least(moving) == 27 * 30 / 100);
        Look touched{27, 27, 50, true, true, true};
        touched.floors = 1;
        CHECK(baldur_load::least(touched) == 27 * 50 / 100);
        Governor g;
        Look busy{27, 27, 950, true, false, false};
        busy.floors = 2;
        CHECK(g.next(baldur_load::kShape[0], 1, busy) == 27);
    }
    {   // the chase's step is a floor like the others: the higher of the two, never above what the temperature allows, and nothing in the dark
        Look l{26, 26, 100, true, false, true, false, 1, 86};
        CHECK(baldur_load::least(l) == 26 * 86 / 100);
        l.chase = 20;
        CHECK(baldur_load::least(l) == 26 * 30 / 100);
        l.chase = 100, l.limit = 12;
        Governor g;
        CHECK(g.next(kShape[1], 5, l) == 12);
        l.lit = false;
        CHECK(baldur_load::least(l) == 26 * 20 / 100);
    }
    // the boost: a finger or pictures take the limit at once, nothing else changes
    {
        Life c{1, 26, 5, {}};
        Look l{26, 20, 100, true, true, false, true};
        CHECK(c.governor.next(kShape[1], c.level, l) == 20);
        l.touched = false, l.moving = true;
        CHECK(c.governor.next(kShape[1], 20, l) == 20);
        l.moving = false;
        for (int n = 0; n < 7; ++n) c.level = c.governor.next(kShape[1], c.level, l);
        CHECK(c.level < 20);                 // back down once nothing moves
        l.lit = false, l.touched = true;
        for (int n = 0; n < 7; ++n) c.level = c.governor.next(kShape[1], c.level, l);
        CHECK(c.level <= 26 * 20 / 100 + 1);   // the panel off: no boost
    }
    // how often it looks
    {
        using baldur_load::lookMs;
        CHECK(lookMs(false, false, 0) == 20 && lookMs(true, false, 1000) == 20);
        CHECK(lookMs(false, true, 0) == 40 && lookMs(false, true, 1000) == 40);
        CHECK(lookMs(true, true, 1000) == 40 && lookMs(true, true, 0) == 250);
        // a job in the dark: from the lowest clock to the highest allowed within two looks, and a night asks for less than five wake-ups a second
        Life c{1, 26, 26, {}};
        uint32_t ms = 0, busy = 10, looks = 0;
        for (; ms < 60000; ms += lookMs(true, true, busy)) c.level = c.governor.next(kShape[1], c.level, {26, 9, busy, false, false, false}), ++looks;
        CHECK(looks <= 4 * 60 + 1 && c.level <= 26 * 20 / 100 + 1);
        busy = 1000;
        c.level = c.governor.next(kShape[1], c.level, {26, 9, busy, false, false, false});
        CHECK(c.level == 9);
    }
    // the big cores' night off
    {
        BigCores c;
        uint64_t t = 1000;
        auto look = [&](bool lit, uint32_t crowd, uint64_t ms = 40) { return c.rest(true, lit, crowd, t += ms); };
        for (int n = 0; n < 1000; ++n) CHECK(!look(true, 10));              // never with a light on
        const uint64_t dark = t;
        while (!look(false, 30)) CHECK(t - dark < 6000);
        CHECK(t - dark >= BigCores::kQuiet);                                // not at once: a display that is off for a moment changes nothing
        for (int n = 0; n < 1000; ++n) CHECK(look(false, n % 2 ? 30 : 700));// what the small cores can do they do
        CHECK(look(false, 1000));                                           // one full look is not yet too much
        CHECK(look(false, 30) && look(false, 1000));
        while (look(false, 1000)) CHECK(t < dark + 100000);                 // but a while of it is
        for (int n = 0; n < 1000; ++n) CHECK(!look(false, 600));            // and they stay until it is really quiet
        for (int n = 0; n < 200; ++n) (void)look(false, 10);
        CHECK(look(false, 10) && !look(true, 10));                          // the light: at once
        for (int n = 0; n < 200; ++n) (void)look(false, 10);
        CHECK(look(false, 10) && !c.rest(false, false, 10, t += 40));       // switched off: at once
        CHECK(!look(false, 10));
        BigCores rare;                                                      // looks that come seldom, or once only
        CHECK(!rare.rest(true, false, 0, 1) && rare.rest(true, false, 0, 10001) && rare.rest(true, false, 1000, 20000) && !rare.rest(true, false, 1000, 20200));
    }
    // asking the clusters: a level that is refused, and heat meanwhile
    {
        using News = baldur::Patience::News;
        Asking asking[2];
        const uint32_t top[2] = {27, 26};
        uint32_t limit[2] = {27, 26}, want[2] = {20, 20}, set[2] = {10, 10}, asked[2] = {}, silent = 0, back = 0;
        bool takes[2] = {false, true}, before[2] = {true, true};
        uint64_t t = 1000;
        const auto turn = [&](uint64_t ms) {
            t += ms;
            askBoth(asking, top, limit, want, set, t, [&](uint32_t d, uint32_t) {return ++asked[d], takes[d];},
                    [&](unsigned d, uint32_t level, bool taken, bool first, News news) {
                        CHECK(level == want[d] && taken == takes[d] && first == before[d]);
                        before[d] = taken;
                        silent += news == News::Silent, back += news == News::Back;
                    });
        };
        for (int n = 0; n < 200; ++n) turn(20);                             // cluster 0 refuses for 4 s: 20 times it is asked, then not for a while
        CHECK(asked[0] == 20 && set[0] == 10 && silent == 1);
        CHECK(asked[1] == 1 && set[1] == 20);                               // the other took it at once
        want[1] = 22;
        turn(20);
        CHECK(asked[1] == 2 && set[1] == 22);                               // and any later one too
        limit[1] = want[1] = 5;
        turn(20);                                                           // and is slowed down at once when it is hot, whatever the first one does
        CHECK(asked[1] == 3 && set[1] == 5);
        limit[0] = want[0] = 9;                                             // now the first is too hot as well: not in up to a minute, four times a second
        const uint32_t sofar = asked[0];
        for (int n = 0; n < 500; ++n) turn(20);
        CHECK(asked[0] - sofar >= 38 && asked[0] - sofar <= 45 && silent == 1);
        takes[0] = true;
        turn(260);
        CHECK(set[0] == 9 && back == 1);
        limit[0] = 27, want[0] = 20;
        turn(20);
        CHECK(set[0] == 20 && asked[1] == 3);                               // and it is asked at once again
        const uint32_t none[2] = {0, 26};                                   // a cluster without levels is never asked
        want[0] = 3;
        askBoth(asking, none, limit, want, set, t, [&](uint32_t, uint32_t) {return false;}, [](unsigned, uint32_t, bool, bool, News) {std::abort();});
    }
    // a firmware that says nothing at the start is asked until it does
    CHECK(settles(0) && settles(-1) && settles(-4) && !settles(-5) && !settles(-6) && !settles(-10) && !settles(-22) && !settles(-110));
    for (unsigned deaf : {0u, 1u, 19u, 20u, 24u, 60u}) {
        unsigned asked = 0, silent = 0;
        uint64_t waited = 0;
        uint32_t longest = 0;
        untilAnswered([&] {return ++asked > deaf;}, [&](uint32_t ms, bool quiet) {CHECK(ms && ms <= 60000); waited += ms, silent += quiet; if (ms > longest) longest = ms;});
        CHECK(asked == deaf + 1 && silent == (deaf >= 20));
        CHECK(deaf >= 20 || waited == 250 * deaf);                          // a short silence costs seconds at most
        CHECK(deaf != 60 || (longest == 60000 && waited < 45 * 60000));
    }
    std::puts("ok");
}
