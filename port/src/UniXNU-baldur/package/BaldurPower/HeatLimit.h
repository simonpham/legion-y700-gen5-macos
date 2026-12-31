// SPDX-License-Identifier: BSD-2-Clause-Patent
// The level the heat leaves each cluster, asked four times a second. Nothing here touches hardware (tests/heat_limit.cpp).
// The only place that knows at which temperature the processors slow down. Whoever wants to raise a clock asks holds() and has no temperatures of its own.
// The processors' sensors: from 93 C on a cluster gives a level back for as long as it gets hotter, from 100 C on three at a time, down to half; from
// 104 C on it takes the lowest. Below 88 C it gets one level more, below 78 C four. The battery is what the hand on the back feels: from 42 C on 78 % of
// the top, from 44.5 C on 55 %, each until it is a degree cooler. A cluster whose sensors do not answer keeps a third.
#pragma once
#include <stdint.h>

namespace baldur_load {

class Heat {
public:
    static constexpr int kNoTemp = -1000, kHot = 930, kCool = 880, kCold = 780, kVeryHot = 1000, kEmergency = 1040;     // 0.1 C
    static constexpr int kWarmBattery = 420, kHotBattery = 445, kBack = 10;
    static constexpr uint32_t kWarm = 78, kLeast = 55;          // percent of the top level

    struct Cluster {
        uint32_t top, ceiling;                                  // the highest level there is, and the highest anybody wants
        bool begins, woke;                                      // the first second after the start; the panel has just come on
    };

    void battery(int t)
    {
        if (t >= kHotBattery) battery_ = kLeast;
        else if (t >= kWarmBattery) battery_ = battery_ < kWarm && t >= kHotBattery - kBack ? battery_ : kWarm;
        else if (t < kWarmBattery - kBack) battery_ = 100;
    }

    // NOW: the level allowed so far. T: the cluster's hottest sensor, or kNoTemp.
    uint32_t next(unsigned d, uint32_t now, int t, const Cluster &c)
    {
        const uint32_t low = c.top / 3 ? c.top / 3 : 1, half = low + low / 2;   // half: a page that opens in between must not take a second
        uint32_t want = now;
        if (t == kNoTemp) want = now < low ? now : low;
        else if (t >= kEmergency) want = 1;
        else if (t >= kVeryHot) want = now > half + 3 ? now - 3 : now < half ? now : half;
        else if (t >= kHot) want = t > last_[d] && now > half ? now - 1 : now;
        else if (t < kCool || c.begins) want = c.begins ? c.ceiling : now + (t < kCold ? 4 : 1);        // a short peak must not be felt for long
        const bool hot = t == kNoTemp || t >= kHot;
        if (c.woke && !hot) want = c.ceiling;                   // the panel is on again: at once
        if (want > c.ceiling) want = c.ceiling;
        // One or two levels are how the 93 C are kept, second by second. As many as a warm battery takes are a limit, and it is one until all are back.
        if (hot && want * 100 <= c.ceiling * kWarm) taken_[d] = true;
        else if (!hot && want >= c.ceiling) taken_[d] = false;
        const uint32_t warm = c.top * battery_ / 100;
        if (want > warm && want > low) want = warm > low ? warm : low;
        last_[d] = t;
        return want;
    }

    const int (&last() const)[2] { return last_; }              // the temperatures of the last look
    uint32_t left() const { return battery_; }                  // percent of the top level that the battery's temperature leaves
    enum class By : uint8_t {Nobody, Battery, Processors};
    // Whose heat holds the clocks down so far that nobody may ask for more. A battery of 42 C only takes the top fifth: a game gets there within minutes, and
    // below that limit it keeps its help. From 44.5 C on it does not.
    By holds() const { return battery_ <= kLeast ? By::Battery : taken_[0] || taken_[1] ? By::Processors : By::Nobody; }

private:
    int last_[2] = {kNoTemp, kNoTemp};
    uint32_t battery_ = 100;
    bool taken_[2] = {};
};

}  // namespace baldur_load
