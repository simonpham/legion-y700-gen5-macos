// SPDX-License-Identifier: BSD-2-Clause-Patent
// What a sleep costs, by the battery's own charge counter: that one goes on counting while all cores stand still. Pure arithmetic (tests/sleep_weight.cpp).
#pragma once
#include <stdint.h>

namespace baldur_idle {

struct Weight {                         // one reading
    int32_t uah, mv;                    // charge left in microampere-hours, voltage
    uint64_t ms;                        // when, by a clock that goes on in a sleep
};
struct Weighed {                        // what lies between readings, added up
    int64_t energy;                     // microampere-hours x millivolts
    int64_t uah;
    uint64_t ms;
    uint32_t times;

    // False: no time between them, or a reading that cannot be one.
    bool add(const Weight &from, const Weight &to)
    {
        if (to.ms <= from.ms || from.uah <= 0 || to.uah <= 0 || from.mv <= 0 || to.mv <= 0) return false;
        const int64_t gone = int64_t(from.uah) - to.uah;            // negative: something charged it
        energy += gone * ((int64_t(from.mv) + to.mv) / 2);
        uah += gone;
        ms += to.ms - from.ms;
        ++times;
        return true;
    }
    int32_t milliwatts() const { return ms ? int32_t(energy * 36 / 10 / int64_t(ms)) : 0; }
};

// What was weighed: the test's sleeps by how deep they were, and the same time awake.
enum WeighedKind : uint32_t { kAwakeDark, kInWfi, kInRetention, kInDeepest, kWithLists, kWeighedKinds };
inline uint32_t weighedKind(bool retain, bool deep, bool lists) { return !retain ? kInWfi : !deep ? kInRetention : !lists ? kInDeepest : kWithLists; }

}  // namespace baldur_idle
