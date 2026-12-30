// SPDX-License-Identifier: BSD-2-Clause-Patent
// Whether higher clocks make more pictures, found out by trying. Nothing here touches hardware (tests/picture_chase.cpp).
// LoadPolicy.h looks at the busiest core. A game's threads wait for each other: one prepares the picture, the next one records it, the graphics chip draws
// it, then it begins again. Each core is half idle, and yet the picture would be done sooner with a higher clock: 49 to 72 a second at the everyday
// clocks, 94 at the highest (measured 30 December 2026). No count of idle time can tell that from a film, which comes 60 times a second at any clock.
// So: while pictures come more slowly than the panel could show them, the highest clock is tried for half a second. More pictures: down again step by step
// for as long as they stay as many. Not more: back, and the next try waits twice as long.
#pragma once
#include <stdint.h>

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
        uint32_t work;                                          // per mille of one core: all cores' together
        bool allowed;                                           // lit, no Low Power Mode, and the rule is on
    };
    static constexpr uint32_t kSettle = 200, kWindow = 500, kLongest = 1500, kEnough = 8;    // ms, ms, ms, pictures
    static constexpr uint32_t kGone = 250, kForgotten = 5000;                                // ms without a picture: over; a new beginning
    static constexpr uint32_t kFirst = 1000, kSeldom = 64000;                                // ms until the next try: doubled from the one to the other
    static constexpr uint32_t kAgain = 10000;                                                // ms at least between two tries because the pictures became fewer
    static constexpr uint32_t kLowerFirst = 8000;                                            // ms until a step lower is tried, doubled up to kSeldom
    static constexpr uint32_t kGain = 106, kKept = 96, kReached = 93, kFell = 85;            // percent
    static constexpr uint32_t kWork = 150;                                                   // less than this, and a clock can change nothing

    uint32_t step() const { return step_; }
    uint32_t rate() const { return held_; }                     // thousandths of a picture a second
    uint32_t tries() const { return tries_; }
    uint32_t helped() const { return helped_; }

    uint32_t next(const Seen &s)
    {
        if (!s.allowed) return stop(s, 0), pause_ = kFirst, step_;
        if (s.pictures != last_) last_ = s.pictures, lastAt_ = s.now;
        else if (s.now - lastAt_ > kGone) return stop(s, phase_ == Phase::Rest ? kept_ : settled()), step_;
        else if (phase_ == Phase::Rest) return step_;
        if (phase_ == Phase::Rest) {
            const bool anew = s.now - stopped_ > kForgotten;
            if (anew) kept_ = 0, held_ = best_ = 0, pause_ = kFirst, tryAt_ = s.now, lowerPause_ = kLowerFirst;
            lowerAt_ = s.now + lowerPause_;
            phase_ = Phase::Hold;
            return begin(s, kept_);
        }
        if (s.now < settled_) return step_;
        if (!open_) return open(s), step_;
        const uint32_t count = s.pictures - from_, ms = uint32_t(s.now - openedAt_);
        if (ms < kWindow || (count < kEnough && ms < kLongest) || !count || s.shown <= fromShown_) return step_;
        const uint32_t rate = uint32_t(uint64_t(count) * 1000000000ull / (s.shown - fromShown_));
        open(s);
        return judge(s, rate);
    }

private:
    enum class Phase : uint8_t {Rest, Hold, Try, Lower};
    Phase phase_ = Phase::Rest;
    bool open_ = false;
    uint32_t step_ = 0, before_ = 0, kept_ = 0;                 // before_: the step a try began at; kept_: for pictures that go on after a short pause
    uint32_t held_ = 0, compare_ = 0, best_ = 0;                // the rate at the step held; the one a try or a lower step is measured against; the best since
    uint32_t last_ = 0, from_ = 0, pause_ = kFirst, lowerPause_ = kLowerFirst, tries_ = 0, helped_ = 0;
    uint64_t lastAt_ = 0, stopped_ = 0, settled_ = 0, openedAt_ = 0, fromShown_ = 0, tryAt_ = 0, lowerAt_ = 0, triedAt_ = 0;

    static bool atLeast(uint32_t rate, uint32_t of, uint32_t percent) { return uint64_t(rate) * 100 >= uint64_t(of) * percent; }
    static uint32_t twice(uint32_t ms) { return ms * 2 < kSeldom ? ms * 2 : kSeldom; }
    uint32_t settled() const { return phase_ == Phase::Try ? before_ : phase_ == Phase::Lower ? step_ + 1 : step_; }

    void stop(const Seen &s, uint32_t keep)
    {
        if (phase_ != Phase::Rest) stopped_ = s.now;
        last_ = s.pictures, lastAt_ = s.now - kGone - 1;
        kept_ = keep, step_ = 0, phase_ = Phase::Rest, open_ = false;
    }
    void open(const Seen &s) { open_ = true, from_ = s.pictures, fromShown_ = s.shown, openedAt_ = s.now; }
    uint32_t begin(const Seen &s, uint32_t step) { return settled_ = s.now + kSettle, open_ = false, step_ = step; }
    uint32_t hold(const Seen &s, uint32_t step, uint32_t rate) { return phase_ = Phase::Hold, held_ = best_ = rate, begin(s, step); }
    uint32_t lower(const Seen &s, uint32_t rate) { return phase_ = Phase::Lower, compare_ = rate, begin(s, step_ - 1); }

    uint32_t judge(const Seen &s, uint32_t rate)
    {
        const uint32_t most = s.hz * 1000;
        switch (phase_) {
        case Phase::Rest: break;
        case Phase::Hold:
            if (rate > best_) best_ = rate;
            if (!atLeast(rate, best_, kFell)) {                 // another scene, or another program: what was learned about the old one does not count
                best_ = rate;
                if (s.now - triedAt_ >= kAgain) pause_ = kFirst, tryAt_ = s.now;
            }
            held_ = rate;
            if (!atLeast(rate, most, kReached) && step_ < kChaseTop && s.work >= kWork && s.now >= tryAt_) {
                ++tries_;
                triedAt_ = s.now, before_ = step_, compare_ = rate, phase_ = Phase::Try;
                return begin(s, kChaseTop);
            }
            if (step_ && s.now >= lowerAt_) return lower(s, rate);
            break;
        case Phase::Try:
            tryAt_ = s.now + pause_;
            pause_ = twice(pause_);
            if (!atLeast(rate, compare_, kGain)) return hold(s, before_, compare_);
            ++helped_;
            lowerPause_ = kLowerFirst;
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

}  // namespace baldur_load
