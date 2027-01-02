// SPDX-License-Identifier: BSD-2-Clause-Patent
// An empty battery: a Mac writes its memory to the disk then and goes off, which this tablet cannot, so the supply just broke off, with files open and disks
// mounted. When the firmware says for a minute that there is next to nothing left and no charger, the tablet is shut down in order while there is still
// charge for it. In a bag it sleeps half an hour at a time and is awake for two seconds: then it stays awake until the minute is over (deciding()).
// Pure logic without a kernel call; BaldurBattery.cpp hands it every complete set of readings (each 20 s).
#pragma once
#include <stdint.h>

namespace baldur_empty {

constexpr uint32_t kAt = 1;                             // percent: some 90 mAh, a quarter of an hour in use, two hours asleep
constexpr uint64_t kForMs = 60000;
constexpr unsigned kReadings = 3;

struct Empty {
    uint64_t sinceMs = 0;
    unsigned readings = 0;
    uint32_t done = 0;                                  // the level that was acted on

    // True when it is time, once for each level: 0 nothing is done, 1 it is only said, 2 the tablet shuts down. The level may be raised while it is already
    // empty. known: the firmware has said whether there is a charger. ma: below 0 the battery gives.
    bool reading(bool known, bool charger, int32_t percent, int32_t ma, uint32_t at, uint64_t ms, uint32_t level)
    {
        if (!known || charger || percent < 0 || percent > int32_t(at) || ma >= 0) {
            readings = 0;
            done = 0;
            return false;
        }
        if (!readings++) sinceMs = ms;
        if (level <= done || readings < kReadings || ms - sinceMs < kForMs) return false;
        done = level;
        return true;
    }
    // It was read as empty, and what follows from that is still to come: no sleep now, or the minute is never over.
    bool deciding(uint32_t level) const { return readings && level > done; }
    // The tablet did not begin to shut down: again after another minute, for the charge is still going.
    void refused(uint64_t ms) { done = 1, sinceMs = ms; }
};

}  // namespace baldur_empty
