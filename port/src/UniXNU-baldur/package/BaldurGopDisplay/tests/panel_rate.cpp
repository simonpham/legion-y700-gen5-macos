// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of PanelRate.h: what happens on a screen, picture by picture, and how much of the time the panel runs at which rate under both rules.
#include <assert.h>
#include <stdio.h>
#include <functional>
#include "../PanelRate.h"
using namespace baldur_panel;

struct Result { double full = 0, half = 0, slowest = 0; unsigned changes = 0; uint64_t firstFull = ~0ull; };

// draws(ms): a picture in this millisecond; finger(ms): one is down. As the driver does it: it looks each 250 ms, and at once when it is told that motion began.
static Result run(uint32_t which, bool clock, unsigned seconds, const std::function<bool(uint64_t)> &draws, const std::function<bool(uint64_t)> &finger = [](uint64_t) { return false; })
{
    RateRule rule;
    Result r;
    uint32_t level = RateRule::kFull;
    for (uint64_t ms = 0; ms < seconds * 1000ull; ++ms) {
        bool now = ms % 250 == 0;
        if (finger(ms)) rule.touched(ms * 1000), now = now || level;
        if (draws(ms)) now = rule.drew(ms * 1000) || (which == 1 && level) || now;
        if (now) {
            const uint32_t next = rule.level(which, clock, ms * 1000);
            r.changes += next != level;
            level = next;
        }
        if (level == RateRule::kFull && ms > 5000 && r.firstFull == ~0ull) r.firstFull = ms;
        (level == 0 ? r.full : level == 1 ? r.half : r.slowest) += 100.0 / (seconds * 1000);
    }
    return r;
}
static void show(const char *what, const Result &a, const Result &b)
{
    printf("%-34s before %3.0f %% full %3.0f %% half %3.0f %% slowest, %3u changes; now %3.0f %3.0f %3.0f, %3u changes\n", what, a.full, a.half, a.slowest, a.changes, b.full, b.half, b.slowest, b.changes);
}

int main()
{
    const auto never = [](uint64_t) { return false; };
    const auto graph = [](uint64_t ms) { return ms % 1000 < 17 && ms % 1000 % 9 == 0; };             // two pictures in a row, once a second
    const auto cursor = [](uint64_t ms) { return ms % 530 == 0; };
    const auto typing = [](uint64_t ms) { return ms % 140 == 0 || ms % 140 == 9; };                  // a key: the letter, the cursor
    const auto film = [](uint64_t ms) { return ms % 125 % 42 == 0 && ms % 125 < 126; };              // 24 a second
    const auto scroll = [](uint64_t ms) { return ms >= 10000 && ms < 12000 && ms % 8 == 0; };        // two seconds of motion

    Result a = run(1, true, 60, never), b = run(2, true, 60, never);
    show("nothing, a program has the clock", a, b);
    assert(a.full > 99 && b.half > 99 && !b.slowest);                   // a slower refresh than 25 ms would be made up by a timer
    a = run(1, false, 60, never), b = run(2, false, 60, never);
    show("nothing, clock off", a, b);
    assert(b.slowest > 99 && b.changes <= 1);
    a = run(1, false, 60, graph), b = run(2, false, 60, graph);
    show("a graph each second", a, b);
    assert(a.full > 99 && b.half > 99 && b.changes <= 1);               // and no jumping up and down with it
    a = run(1, false, 60, cursor), b = run(2, false, 60, cursor);
    show("a cursor", a, b);
    assert(a.full > 99 && b.half > 99 && b.changes <= 1);
    a = run(1, true, 60, typing), b = run(2, true, 60, typing);
    show("typing", a, b);
    assert(b.half > 99 && b.changes <= 1);
    a = run(1, true, 60, film), b = run(2, true, 60, film);
    show("a film, 24 pictures a second", a, b);
    assert(b.full > 99 && b.changes <= 2);                              // on 60 Hz its pictures would stand 33 and 50 ms in turns
    a = run(1, true, 60, scroll), b = run(2, true, 60, scroll);
    show("two seconds of motion", a, b);
    assert(b.firstFull - 10000 <= 17 && b.changes <= 4 && b.full > 4 && b.full < 6);                 // full with the third picture
    const auto finger = [](uint64_t ms) { return ms >= 20000 && ms < 20050; };
    a = run(1, false, 60, never, finger), b = run(2, false, 60, never, finger);
    show("a finger, nothing drawn", a, b);
    assert(b.firstFull == 20000);                                       // before anything is drawn
    b = run(0, false, 60, never);
    assert(b.full > 99 && !b.changes);

    // The first rule: the frame clock for half a second and no picture, a minute after the last one. Full for two seconds from its start, half until the 30th.
    RateRule quiet;
    quiet.drew(0);
    const uint64_t start = 60000000;
    assert(quiet.level(1, false, start) == RateRule::kSlowest);
    quiet.clockBegan(start);
    assert(quiet.level(1, true, start) == RateRule::kFull && quiet.level(1, false, start + 600000) == RateRule::kFull);
    assert(quiet.level(1, false, start + 2100000) == RateRule::kHalf && quiet.level(1, false, start + 30100000) == RateRule::kSlowest);
    assert(quiet.level(2, false, start + 600000) == RateRule::kSlowest);         // the second looks at pictures and fingers only

    // The very beginning of the clock is a moment as any other, and a picture long ago is not "soon".
    RateRule rule;
    assert(!rule.moving(0) && !rule.drew(0) && !rule.drew(10) && rule.drew(20) && !rule.drew(30) && rule.motions == 1 && rule.pictures == 4);
    assert(rule.moving(700000) && !rule.moving(700030));
    puts("panel rate: all right");
}
