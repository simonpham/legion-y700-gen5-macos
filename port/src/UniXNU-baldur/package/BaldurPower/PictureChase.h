// SPDX-License-Identifier: BSD-2-Clause-Patent
// Whether higher clocks make more pictures, found out by trying. Nothing here touches hardware (tests/picture_chase.cpp).
// LoadPolicy.h looks at the busiest core. A game's threads wait for each other: one prepares the picture, the next one records it, the graphics chip draws
// it, then it begins again. Each core is half idle, and yet the picture would be done sooner with a higher clock: 49 to 72 a second at the everyday
// clocks, 94 at the highest (measured 30 December 2026). No count of idle time can tell that from a film, which comes 60 times a second at any clock.
// So: while pictures come more slowly than the panel could show them, the highest clock is tried for half a second. More pictures: down again step by step
// for as long as they stay as many. Not more: back, and the next try waits twice as long.
// Pictures also come faster by themselves, and then a try must not take the credit. A clock can only shorten the part of a picture's time in which the
// processors work: 19 of 116 ms on a lock screen with 8.6 pictures a second. Where that is little nothing is tried, and more pictures than it allows are not the
// clock's doing. What is left has to go away again with the clock: up, back and up again, more pictures both times. With one comparison alone
// such a screen was held at the highest clocks for minutes, 3.1 W instead of 2.3 (1 January 2027).
// It is for a cool tablet. While the heat holds the clocks down (HeatLimit.h, which alone knows from when to when) it asks for nothing: a floor below the
// limit still works against it, for as long as pictures come late (45 % for an open App Store, the battery over 44 C, 30 December 2026). Afterwards it
// waits a little, and twice as long if it was its own clocks that made the processors hot again.
#pragma once
#include <stddef.h>
#include <stdint.h>
#include "HeatLimit.h"

namespace baldur_load {

struct ChaseStep { uint8_t percent, rung; };                    // the least level of both clusters, percent of the top; the memory's least rung (MemoryPolicy.h)
constexpr ChaseStep kChase[] = {{0, 0}, {45, 3}, {58, 4}, {72, 5}, {86, 7}, {100, 9}};
constexpr uint32_t kChaseTop = sizeof kChase / sizeof kChase[0] - 1;

class Chase {
public:
    struct Seen {
        uint64_t now;                                           // ms, any clock
        uint32_t pictures;                                      // so far
        uint64_t shown;                                         // us: when the last one came
        uint32_t hz;                                            // the most the panel shows
        uint32_t work;                                          // per mille of one core: all cores' together, since the last look
        bool allowed;                                           // lit, no Low Power Mode, and the rule is on
        Heat::By heat = Heat::By::Nobody;                       // whose heat holds the clocks down
    };
    enum class Back : uint8_t {No, Battery, Processors, Cooling};       // whether it stands back, and why; Cooling: the heat is over, not yet the wait
    static constexpr uint32_t kSettle = 200, kWindow = 500, kLongest = 1500, kEnough = 8;    // ms, ms, ms, pictures
    static constexpr uint32_t kGone = 250, kForgotten = 5000;                                // ms without a picture: over; a new beginning
    static constexpr uint32_t kFirst = 1000, kSeldom = 64000;                                // ms until the next try: doubled from the one to the other
    static constexpr uint32_t kAgain = 10000;                                                // ms at least between two tries because the pictures became fewer, doubled until one helps
    static constexpr uint32_t kLowerFirst = 8000;                                            // ms until a step lower is tried, doubled up to kSeldom
    static constexpr uint32_t kGain = 106, kKept = 96, kReached = 93, kFell = 85;            // percent
    static constexpr uint32_t kWork = 150;                                                   // less than this, and a clock can change nothing
    static constexpr uint32_t kWorth = 150;                                                  // percent of the pictures that must be possible for a try
    static constexpr uint32_t kCooled = 4000;                                                // ms without heat until it goes on, doubled up to kSeldom

    uint32_t step() const { return step_; }
    uint32_t rate() const { return held_; }                     // thousandths of a picture a second
    uint32_t tries() const { return tries_; }
    uint32_t helped() const { return helped_; }
    uint32_t work() const { return seen_; }                     // per mille of one core, on average while the last rate was counted
    Back back() const { return back_; }

    uint32_t next(const Seen &s)
    {
        back_ = heat(s);
        if (back_ != Back::No) held_ = 0;                       // no rate: nothing is counted meanwhile
        if (!s.allowed || back_ != Back::No) return stop(s, 0), pause_ = kFirst, step_;
        if (s.pictures != last_) last_ = s.pictures, lastAt_ = s.now;
        else if (s.now - lastAt_ > kGone) return stop(s, phase_ == Phase::Rest ? kept_ : settled()), step_;
        else if (phase_ == Phase::Rest) return step_;
        if (phase_ == Phase::Rest) {
            const bool anew = s.now - stopped_ > kForgotten;
            if (anew) kept_ = 0, held_ = best_ = 0, pause_ = kFirst, again_ = kAgain, tryAt_ = s.now, lowerPause_ = kLowerFirst;
            lowerAt_ = s.now + lowerPause_;
            phase_ = Phase::Hold;
            return begin(s, kept_);
        }
        if (s.now < settled_) return step_;
        if (!open_) return open(s), step_;
        work_ += s.work, ++looks_;
        const uint32_t count = s.pictures - from_, ms = uint32_t(s.now - openedAt_);
        if (ms < kWindow || (count < kEnough && ms < kLongest) || !count || s.shown <= fromShown_) return step_;
        const uint32_t rate = uint32_t(uint64_t(count) * 1000000000ull / (s.shown - fromShown_)), work = work_ / looks_;
        seen_ = work;
        open(s);
        return judge(s, rate, work);
    }

private:
    enum class Phase : uint8_t {Rest, Hold, Try, Back, Again, Lower};     // Back: at the step before the try; Again: the try once more
    Phase phase_ = Phase::Rest;
    bool open_ = false;
    uint32_t step_ = 0, before_ = 0, kept_ = 0;                 // before_: the step a try began at; kept_: for pictures that go on after a short pause
    uint32_t gained_ = 0, held_ = 0, compare_ = 0, best_ = 0;   // what a try brought; the rate at the step held; the one a try or a lower step is measured against; the best since
    uint32_t work_ = 0, looks_ = 0, worked_ = 0, seen_ = 0;                // the work of all looks since open() and their number; on average before a try
    uint32_t last_ = 0, from_ = 0, pause_ = kFirst, again_ = kAgain, lowerPause_ = kLowerFirst, tries_ = 0, helped_ = 0;
    uint64_t lastAt_ = 0, stopped_ = 0, settled_ = 0, openedAt_ = 0, fromShown_ = 0, tryAt_ = 0, lowerAt_ = 0, triedAt_ = 0;
    Back back_ = Back::No;
    uint32_t cooling_ = kCooled;                                // how long it waits after the heat,
    uint64_t coolAt_ = 0;                                       // and until when

    static bool atLeast(uint32_t rate, uint32_t of, uint32_t percent) { return uint64_t(rate) * 100 >= uint64_t(of) * percent; }
    // us: the least time from one picture to the next that a higher clock could bring, now RATE a second and the processors working WORK per mille of the time:
    // as if that work took no time at all, and the panel's beat, for which each picture waits, came one earlier.
    static uint32_t soonest(uint32_t rate, uint32_t work, uint32_t hz)
    {
        const uint32_t rest = work < 1000 ? uint32_t(1000000000ull / rate * (1000 - work) / 1000) : 0, beat = hz ? 1000000 / hz : 0;
        return rest > beat ? rest - beat : 0;
    }
    static bool possible(uint32_t rate, uint32_t before, uint32_t work, uint32_t hz) { return uint64_t(rate) * soonest(before, work, hz) <= 1000000000ull; }
    static bool worth(uint32_t rate, uint32_t work, uint32_t hz) { return uint64_t(rate) * soonest(rate, work, hz) <= 1000000000ull * 100 / kWorth; }
    static uint32_t twice(uint32_t ms) { return ms * 2 < kSeldom ? ms * 2 : kSeldom; }
    uint32_t settled() const { return phase_ == Phase::Try || phase_ == Phase::Back || phase_ == Phase::Again ? before_ : phase_ == Phase::Lower ? step_ + 1 : step_; }

    Back heat(const Seen &s)
    {
        if (s.heat == Heat::By::Nobody) return s.now < coolAt_ ? Back::Cooling : Back::No;
        if (back_ == Back::No) {
            if (s.now >= coolAt_ + kSeldom) cooling_ = kCooled;
            else if (step_) cooling_ = twice(cooling_);
        }
        coolAt_ = s.now + cooling_;
        return s.heat == Heat::By::Battery ? Back::Battery : Back::Processors;
    }
    void stop(const Seen &s, uint32_t keep)
    {
        if (phase_ != Phase::Rest) stopped_ = s.now;
        last_ = s.pictures, lastAt_ = s.now - kGone - 1;
        kept_ = keep, step_ = 0, phase_ = Phase::Rest, open_ = false;
    }
    void open(const Seen &s) { open_ = true, work_ = looks_ = 0, from_ = s.pictures, fromShown_ = s.shown, openedAt_ = s.now; }
    uint32_t begin(const Seen &s, uint32_t step) { return settled_ = s.now + kSettle, open_ = false, step_ = step; }
    uint32_t hold(const Seen &s, uint32_t step, uint32_t rate) { return phase_ = Phase::Hold, held_ = best_ = rate, begin(s, step); }
    uint32_t lower(const Seen &s, uint32_t rate) { return phase_ = Phase::Lower, compare_ = rate, begin(s, step_ - 1); }

    uint32_t judge(const Seen &s, uint32_t rate, uint32_t work)
    {
        const uint32_t most = s.hz * 1000;
        switch (phase_) {
        case Phase::Rest: break;
        case Phase::Hold:
            if (rate > best_) best_ = rate;
            if (!atLeast(rate, best_, kFell)) {                 // another scene, or another program: what was learned about the old one does not count
                best_ = rate;
                if (s.now - triedAt_ >= again_) pause_ = kFirst, tryAt_ = s.now, again_ = twice(again_);
                lowerPause_ = kLowerFirst;
                if (lowerAt_ > s.now + kLowerFirst) lowerAt_ = s.now + kLowerFirst;
            }
            held_ = rate;
            if (!atLeast(rate, most, kReached) && step_ < kChaseTop && work >= kWork && worth(rate, work, s.hz) && s.now >= tryAt_) {
                ++tries_;
                triedAt_ = s.now, before_ = step_, compare_ = rate, worked_ = work, phase_ = Phase::Try;
                return begin(s, kChaseTop);
            }
            if (step_ && s.now >= lowerAt_) return lower(s, rate);
            break;
        case Phase::Try:
            tryAt_ = s.now + pause_;
            pause_ = twice(pause_);
            if (!atLeast(rate, compare_, kGain) || !possible(rate, compare_, worked_, s.hz)) return hold(s, before_, compare_);
            gained_ = rate, phase_ = Phase::Back;
            return begin(s, before_);
        case Phase::Back:
            if (!atLeast(gained_, rate, kGain)) return hold(s, before_, rate);      // as many without it
            compare_ = rate, phase_ = Phase::Again;
            return begin(s, kChaseTop);
        case Phase::Again:
            if (!atLeast(rate, compare_, kGain)) return hold(s, before_, compare_);
            ++helped_;
            lowerPause_ = kLowerFirst, again_ = kAgain;
            return lower(s, rate);
        case Phase::Lower:
            // As many as the panel shows is enough; otherwise a step less must cost next to nothing.
            if (atLeast(rate, compare_, kKept) && (!atLeast(compare_, most, kReached) || atLeast(rate, most, kReached))) {
                if (step_) return lower(s, rate);
                return hold(s, 0, rate);
            }
            lowerAt_ = s.now + lowerPause_;
            lowerPause_ = twice(lowerPause_);
            return hold(s, step_ + 1, compare_);
        }
        return step_;
    }
};

// debug.baldur_cpu_pictures. PRINT: snprintf. LEFT: percent of the clocks that a warm battery leaves.
struct Chased { uint32_t step, rate, tries, helped, left; Chase::Back back; uint32_t work = 0; };
template <typename Print> int tell(const Chased &c, char *text, size_t room, Print print)
{
    const char *why = "";
    switch (c.back) {
    case Chase::Back::No: break;
    case Chase::Back::Battery: why = "; it stands back: the battery is too warm and leaves"; break;
    case Chase::Back::Processors: why = "; it stands back: the processors are too hot"; break;
    case Chase::Back::Cooling: why = "; it stands back: it was too hot a moment ago"; break;
    }
    const uint32_t step = c.step <= kChaseTop ? c.step : 0;
    int n = print(text, room, "step %u of %u (%u %% of the clocks at least), %u.%u pictures a second at %u %% of one core, tried %u times, helped %u times%s", step, kChaseTop,
                  kChase[step].percent, c.rate / 1000, c.rate / 100 % 10, c.work / 10, c.tries, c.helped, why);
    if (c.back == Chase::Back::Battery && n > 0 && size_t(n) < room) n += print(text + n, room - size_t(n), " %u %% of the clocks", c.left);
    return n;
}

}  // namespace baldur_load
