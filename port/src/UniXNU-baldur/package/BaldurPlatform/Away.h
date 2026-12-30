// SPDX-License-Identifier: BSD-2-Clause-Patent
// A sleep's crash record (LastWords.h) is over when everybody is back, and not before: the radio may need longer than the sleep waits for it, and if the
// machine stops in that time the record is all there is. Turn: one asks another thread for something and waits, but not for ever. Away: who is not back yet.
#pragma once
#include <stdint.h>

namespace baldur_away {

class Turn {
    uint32_t waits_ = 0;
public:
    void begin() { __atomic_store_n(&waits_, 1u, __ATOMIC_SEQ_CST); }
    bool waiting() const { return __atomic_load_n(&waits_, __ATOMIC_SEQ_CST) != 0; }
    // The one that was asked is done. False: nobody waits any more, or nobody ever asked.
    bool finish() { return __atomic_exchange_n(&waits_, 0u, __ATOMIC_SEQ_CST) != 0; }
    // The one that waits goes on. True: it is still not done, and its finish will say false.
    bool giveUp() { return finish(); }
};

class Away {
    uint32_t count_ = 0;
public:
    void begin() { __atomic_store_n(&count_, 1u, __ATOMIC_SEQ_CST); }           // the sleep itself
    void another() { __atomic_fetch_add(&count_, 1u, __ATOMIC_SEQ_CST); }
    bool back()                                                                 // true: that was the last one
    {
        uint32_t now = __atomic_load_n(&count_, __ATOMIC_SEQ_CST);
        while (now && !__atomic_compare_exchange_n(&count_, &now, now - 1, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {}
        return now == 1;
    }
};

}  // namespace baldur_away
