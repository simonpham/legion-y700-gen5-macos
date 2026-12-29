// SPDX-License-Identifier: BSD-2-Clause-Patent
// Nobody has touched the tablet for a while, in two steps:
//   after the owner's minutes         the panel goes dark ("BaldurIdleDark"). macOS does not know it and does not lock: the owner only looked away, and a touch
//                                     brings everything back at once.
//   kIdleRestsAfter seconds later     macOS's display goes to sleep as well, as on every Mac, and "Lock Screen" in System Settings says whether that locks.
//                                     Until then macOS draws 120 pictures a second behind the dark panel: 770 mW instead of 500.
// A film or a call keeps the panel lit, and one that starts in the dark keeps macOS's display awake. With a monitor only the tablet's panel goes dark.
#pragma once
#include <stdbool.h>

enum { kIdleRestsAfter = 300 };             // seconds in the dark
enum { kIdleLooks = 10 };                   // seconds: so long may a program wake the display while nobody is there; the same as with a closed lid

struct IdleRest { double awake; };          // since when macOS's display has been on although it should rest; 0: it rests, or need not

static inline bool idle_dark(bool dark, double idle, long minutes, bool plays) { return minutes > 0 && idle >= (double)minutes * 60 && (dark || !plays); }

// true: ask for the display's sleep now. `needed`: a film, a call, a monitor, or the lid, which has its own rule (LidRest.h).
static inline bool idle_rests(struct IdleRest *r, double now, bool dark, double idle, long minutes, bool asleep, bool needed) {
    if (!dark || asleep || needed || idle < (double)minutes * 60 + kIdleRestsAfter) { r->awake = 0; return false; }
    if (r->awake == 0) r->awake = now;
    if (now - r->awake < kIdleLooks) return false;
    r->awake = now;                         // should it stay awake, once more after that time
    return true;
}
