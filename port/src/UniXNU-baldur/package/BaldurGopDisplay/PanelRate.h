// SPDX-License-Identifier: BSD-2-Clause-Patent
// How many refreshes the panel gets. At 120 Hz the lit, idle tablet takes 0.5 W more than at 60 (28 December 2026, 2.75 against 2.24 W), and nearly every
// picture on a quiet desktop is a lone one: a clock's minute, a graph once a second, a cursor.
//
// The first rule (baldur-idle=1) kept the full rate for two seconds after any picture and for as long as any program had macOS's frame clock running, so one graph
// that is drawn each second held 120 Hz for good. The second (baldur-idle=2) looks at how the pictures come: only some in a row, or a finger, are motion. A lone picture
// is shown at 60 Hz, at most one short refresh later than otherwise, and the rate does not jump up and down with it.
//
// The slowest rate stays for a screen on which nothing at all happens and whose frame clock is off: macOS is told each refresh, and a tick that is missing for 25 ms
// is made up by a timer. No kernel headers: tests/panel_rate.cpp.
#pragma once
#include <stdint.h>

namespace baldur_panel {

struct RateRule {
    static constexpr uint32_t kFull = 0, kHalf = 1, kSlowest = 2;       // the level: PanelScan.cpp, levelLines()
    static constexpr uint64_t kFirstHold = 2000, kStill = 30000;        // ms
    static constexpr uint32_t kRow = 3;                                 // so many pictures,
    static constexpr uint64_t kGapUs = 60000;                           // each so soon after the one before, are motion; a film has one every 42 ms at the slowest
    static constexpr uint64_t kMotionHold = 700, kFingerHold = 2000;    // ms after the last of them, after a finger
    static constexpr uint64_t kNever = 0;

    uint64_t picture = kNever, motion = kNever, finger = kNever, began = kNever;        // moments in us, + 1
    uint32_t row = 0;
    uint32_t pictures = 0, motions = 0;                                 // all of them; how often motion began

    // The thread that draws: a picture is about to come. True: motion began with it, the full rate is wanted now.
    bool drew(uint64_t us)
    {
        const bool soon = picture && us + 1 - picture <= kGapUs, was = moving(us);
        __atomic_store_n(&picture, us + 1, __ATOMIC_RELEASE), ++pictures;
        row = soon ? row + 1 : 1;
        if (row < kRow) return false;
        __atomic_store_n(&motion, us + 1, __ATOMIC_RELEASE);
        if (!was) ++motions;
        return !was;
    }
    // Any thread: a finger, or the screen has just been lit.
    void touched(uint64_t us) { __atomic_store_n(&finger, us + 1, __ATOMIC_RELEASE); }

    // macOS has started its frame clock: a use of the screen by the first rule, even if no picture comes of it.
    void clockBegan(uint64_t us) { __atomic_store_n(&began, us + 1, __ATOMIC_RELEASE); }

    bool moving(uint64_t us) const { return within(motion, us, kMotionHold) || within(finger, us, kFingerHold); }

    // which: baldur-idle. clock: macOS's frame clock runs.
    uint32_t level(uint32_t which, bool clock, uint64_t us) const
    {
        if (!which) return kFull;
        const bool recent = within(picture, us, kFirstHold) || within(finger, us, kFirstHold), still = !within(picture, us, kStill) && !within(finger, us, kStill);
        if (which == 1) return clock || recent || within(began, us, kFirstHold) ? kFull : still && !within(began, us, kStill) ? kSlowest : kHalf;
        return moving(us) ? kFull : still && !clock ? kSlowest : kHalf;
    }

private:
    // moment may be later than us: another thread has just written it.
    static bool within(const uint64_t &when, uint64_t us, uint64_t ms)
    {
        const uint64_t moment = __atomic_load_n(&when, __ATOMIC_ACQUIRE);
        return moment && (moment > us || us + 1 - moment < ms * 1000);
    }
};

}  // namespace baldur_panel
