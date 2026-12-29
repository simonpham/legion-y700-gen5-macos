// SPDX-License-Identifier: BSD-2-Clause-Patent
// What the touch controller has to know about the charger. A charger moves the tablet's ground, and the panel's sensors see that as touches; the firmware measures
// in another way once it is told that one is there. This tablet's Android tells it at each change (nvt_set_charger in nvt_36xxx.ko: host commands 0x53 and 0x51).
// The rule alone, without the bus: tests/touch_charger.cpp.
#pragma once
#include <stdint.h>

namespace baldur_touch {
class Charger {
public:
    static constexpr uint8_t kPlugged = 0x53, kUnplugged = 0x51;
    static constexpr unsigned kTries = 3;
    static constexpr uint64_t kPauseMs = 1000;

    // The command to send now, 0: none. there: 1 a charger, 0 none, -1 nobody knows yet.
    uint8_t next(int there, uint64_t ms)
    {
        if (there < 0) return 0;
        const int8_t now = there ? 1 : 0;
        if (now != wanted) wanted = now, tries = 0;
        if (knows == wanted || tries >= kTries || (tries && ms - lastMs < kPauseMs)) return 0;
        ++tries, lastMs = ms;
        return wanted ? kPlugged : kUnplugged;
    }
    void taken() { knows = wanted; }                     // the firmware has taken the command next() gave
    void loaded() { knows = -1, tries = 0; }             // it was given its firmware again and knows nothing any more
    int8_t known() const { return knows; }               // what the firmware knows: 1 a charger, 0 none, -1 nothing
    bool givenUp() const { return knows != wanted && tries >= kTries; }

private:
    int8_t knows = -1, wanted = -1;
    unsigned tries = 0;
    uint64_t lastMs = 0;
};
}  // namespace baldur_touch
