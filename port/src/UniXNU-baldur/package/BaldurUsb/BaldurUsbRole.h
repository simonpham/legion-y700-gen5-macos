// SPDX-License-Identifier: BSD-2-Clause-Patent
#pragma once
// Which end of the cable the port is when it may choose by itself (baldur-usb-role=2). Two hosts at one cable wait for each other and neither says a word;
// all that is seen is that 5 V come in. So when they come and nothing answers for as long as a device would need, the port tries the other end: a computer
// resets a new device within a second, a charger never does. One try for each time the 5 V come, at one connector after the other; then it is a host
// again. Found, it stays a device until the 5 V go, or until the computer has not used the bus for a minute: it sleeps, or its cable was pulled while a charger
// feeds the other connector. A computer that sleeps when it is plugged in is not found; the switch (1) or plugging again helps.
// tests/usb_role_host.cpp goes through it.
#include <stdint.h>

class RoleChooser {
public:
    static constexpr uint32_t kAnswer = 3000, kTry = 2500, kAsleep = 60000;     // ms: a device behind a hub answers sooner; each connector; without the bus

    // As a host, at every look. fed: 5 V come in (1), not (0), not known (-1). used: something is at a root port. true: be a device now.
    bool tryDevice(uint64_t ms, int fed, bool used)
    {
        if (fed != 1) return fed_ = tried_ = false;
        if (!fed_ || used) fed_ = true, since_ = ms;
        if (used || tried_ || ms - since_ < kAnswer) return false;
        begin(ms);
        return true;
    }

    // The port is a device from now on, by the rule above or because it was told to.
    void begin(uint64_t ms) { fed_ = tried_ = true, found_ = false, since_ = ms; }

    // As a device, at every look. seen: a computer has reset it. unused: ms since the bus went quiet for good. false: be a host again.
    bool stay(uint64_t ms, int fed, bool seen, uint32_t unused)
    {
        if (fed != 1) return fed_ = tried_ = false;                             // pulled: the next time counts anew
        if (seen) found_ = true;
        if (!found_) return ms - since_ < 2 * kTry;
        if (unused < kAsleep) return true;
        return fed_ = tried_ = false;                                           // looked for once more, then a host
    }

    // Where a device listens: the bottom connector first (it charges fastest), then the side one. Found, it stays where it was found.
    unsigned connector(uint64_t ms, bool seen)
    {
        if (!seen && !found_) second_ = ms - since_ >= kTry;
        return second_;
    }

private:
    uint64_t since_ = 0;
    bool fed_ = false, tried_ = false, found_ = false, second_ = false;
};
