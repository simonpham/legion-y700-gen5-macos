// SPDX-License-Identifier: BSD-2-Clause-Patent
// The cores look after each other: one that sleeps past its own timer is written down and called. On 30 December 2026 core 5 went to its retention state with
// a timer a second ahead and did not come back for 29 s, neither for the timer nor for another core; the log's writer waited for it, and its watch ended macOS.
// In 1012 reports before, no core had come more than 1.6 ms after its timer. What lost the ring is not known: this says it the next time, and goes on.
#pragma once
#include <stdint.h>

namespace baldur_idle {

struct Nap {uint64_t since, timer;};            // when the wait began, 0 between two; when the core's timer rings, ~0 never
struct Lines {bool known, enabled, pending, active;};       // the core's own timer line, as the interrupt controller has it
struct Incident {
    uint64_t since;                             // which nap
    uint32_t calls;
    Lines line;                                 // before the first call
};

constexpr uint64_t kNoTimer = ~0ull;

inline bool overslept(const Nap &nap, uint64_t now, uint64_t grace)
{
    if (!nap.since || nap.timer == kNoTimer) return false;
    const uint64_t due = nap.timer > nap.since ? nap.timer : nap.since;
    return now > due && now - due > grace;
}

// ICC_SGI1R_EL1 for SGI 0, the call between cores, to the core with this affinity. Without anything set for it its handler finds nothing to do.
constexpr uint64_t callOf(uint64_t affinity)
{
    return (affinity & 0xff00000000ull) << 16 | (affinity & 0xff0000) << 16 | (affinity & 0xff00) << 8 | 1ull << (affinity & 0xf);
}

// By a core that has just woken, interrupts masked, one core at a time. Board: nap(core), line(core), call(core). Returns how many oversleep.
template <class Board, unsigned N> unsigned lookAfter(Board &board, Incident (&told)[N], unsigned self, uint64_t now, uint64_t grace)
{
    unsigned found = 0;
    for (unsigned n = 0; n < N; ++n) {
        if (n == self) continue;
        const Nap nap = board.nap(n);
        if (!overslept(nap, now, grace)) continue;
        ++found;
        if (told[n].since != nap.since) told[n] = {nap.since, 0, board.line(n)};
        ++told[n].calls;
        board.call(n);
    }
    return found;
}

}  // namespace baldur_idle
