// SPDX-License-Identifier: BSD-2-Clause-Patent
// When the log's writer stands still for good (SourceStorage.cpp). Asked once a second.
#pragma once
#include <stdint.h>

// The writer waits for the storage. A command that got lost there is noticed after 10 s and then repaired, in up to five resets of the controller. That
// is no hang: the seconds do not count while it goes on, and afterwards the writer has its full time again. Until the repair begins the writer may have slept
// (BootLog.c, LogDarkPeriodMs) and then waited for that command; the rest is margin.
struct LogStall {
    static constexpr unsigned kWriterSleeps = 10, kCommandLost = 10, kSeconds = kWriterSleeps + kCommandLost + 10;
    uint32_t last, repairsLast = 0;
    unsigned still = 0;
    explicit LogStall(uint32_t rounds) : last(rounds) {}
    // repairs: grows with each one, odd while one goes on (native_ufs_repairs). One command is taken back within milliseconds, between two looks.
    bool look(uint32_t rounds, uint32_t repairs)
    {
        still = rounds == last && repairs == repairsLast && !(repairs & 1) ? still + 1 : 0;
        last = rounds, repairsLast = repairs;
        return still >= kSeconds;
    }
};
