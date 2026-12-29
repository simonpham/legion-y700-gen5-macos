// SPDX-License-Identifier: BSD-2-Clause-Patent
// When macOS's view of itself is collected (BaldurDesktop/lab.sh) while somebody uses the tablet. Plain C++, tests/report_times.cpp runs it.
#pragma once
#include <stdint.h>

// One collection keeps one or two cores busy for 8 to 18 seconds, most of it for the log, and writes some tens of MB. That is the price for knowing what
// went wrong when the user says that something did. On a dark tablet it is not worth it: it was a tenth of what the tablet took there, and nothing
// happens that nobody sees. The first one is made even so: a start that ends in the dark should tell why.
class ReportTimes {
    uint32_t every_, next_;

public:
    static constexpr uint32_t kFirst = 150, kEvery = 600;               // seconds after the start
    explicit ReportTimes(uint32_t every = kEvery) : every_(every), next_(kFirst) {}
    // room: there is place for more reports.
    bool due(uint32_t second, bool lit, bool room)
    {
        if (!every_ || second < next_ || !room || (!lit && next_ != kFirst)) return false;
        next_ = second + every_;
        return true;
    }
};
