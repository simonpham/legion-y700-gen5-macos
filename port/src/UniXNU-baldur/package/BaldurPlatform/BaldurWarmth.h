// SPDX-License-Identifier: BSD-2-Clause-Patent
// The battery's temperature for the processors' and the GPU's clocks, tenths of a degree. Pure logic, tests/warmth.cpp.
// The first reading comes 35 to 70 s after the start; until then 25.0, so that the start isn't slowed down. With none after two minutes (the SOCCP has
// stayed silent for the next system before), or when the readings stop later, nobody knows how warm the battery gets: then the last one goes on counting,
// and never less than 42.5, from where on both clocks are held lower. 25.0 there would lift the limits of a hot battery.
#pragma once
#include <stdint.h>

namespace baldur_warmth {

constexpr int32_t kUnknown = -1000, kNotYet = 250, kAtLeast = 425;
constexpr uint64_t kStart = 120;                         // seconds

class Warmth {
    int32_t last_ = kUnknown;                           // read and written by both clocks' threads

public:
    int32_t of(int32_t reading, uint64_t sinceStart)
    {
        if (reading > kUnknown) {
            __atomic_store_n(&last_, reading, __ATOMIC_RELAXED);
            return reading;
        }
        const int32_t last = __atomic_load_n(&last_, __ATOMIC_RELAXED);
        return last == kUnknown && sinceStart < kStart ? kNotYet : last > kAtLeast ? last : kAtLeast;
    }
};

}  // namespace baldur_warmth
