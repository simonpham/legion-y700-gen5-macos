// SPDX-License-Identifier: BSD-2-Clause-Patent
// The way back when nobody can hold the power key: baldur-return=<s> restarts the tablet, and so into Android, that long after the start, unless somebody's
// desktop came up or somebody called it off. The kernel knows of the desktop by itself: WindowServer tells it of every login. (Y700.app used to say so, and
// when that did not start, a tablet in use was restarted: games38.) debug.baldur_return sets it anew, for the length of a risky test; no desktop calls that off.
// A crash and a system that stands still have their own ways back; this one is for a system that runs and lets nobody in. Plain C++, tests/return_timer.cpp
// runs it. One writer at a time: the caller's lock.
#pragma once
#include <stdint.h>

class ReturnTimer {
    uint32_t due_ = 0;                                                  // the second it restarts, 0: never. Written by whoever sets it, read by the thread
    bool untilDesktop_ = false;                                         // set from the boot line, and nobody has set it anew

public:
    static constexpr uint32_t kShortest = 60, kLongest = 7200;          // a restart takes the file systems some seconds; a typing error is no restart now
    static constexpr bool allowed(uint32_t after) { return !after || (after >= kShortest && after <= kLongest); }
    // From the boot line, where nobody hears a refusal: what is out of range is brought into it.
    static constexpr uint32_t fromWord(uint32_t after) { return !after ? 0 : after < kShortest ? kShortest : after > kLongest ? kLongest : after; }

    void start(uint32_t now, uint32_t word)
    {
        (void)set(now, fromWord(word));
        untilDesktop_ = word;
    }
    bool waitsForDesktop() const { return untilDesktop_; }
    void desktopIsUp(uint32_t now) { if (untilDesktop_) (void)set(now, 0); }

    bool set(uint32_t now, uint32_t after)
    {
        if (!allowed(after)) return false;
        untilDesktop_ = false;
        __atomic_store_n(&due_, after ? now + after : 0, __ATOMIC_RELEASE);
        return true;
    }
    uint32_t left(uint32_t now) const                                   // 0 only when it is off
    {
        const uint32_t due = __atomic_load_n(&due_, __ATOMIC_ACQUIRE);
        return !due ? 0 : due > now ? due - now : 1;
    }
    bool over(uint32_t now) const
    {
        const uint32_t due = __atomic_load_n(&due_, __ATOMIC_ACQUIRE);
        return due && now >= due;
    }
};
