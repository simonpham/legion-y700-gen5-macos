// SPDX-License-Identifier: BSD-2-Clause-Patent
// Nobody has touched the tablet for a while, in two steps:
//   after the owner's minutes         the panel goes dark ("BaldurIdleDark"). macOS does not know it and does not lock: the owner only looked away, and a touch
//                                     brings everything back at once.
//   kIdleRestsAfter seconds later     macOS's display goes to sleep as well, as on every Mac, and "Lock Screen" in System Settings says whether that locks.
//                                     Until then macOS draws 120 pictures a second behind the dark panel: 770 mW instead of 500.
//   kIdleClosesAfter seconds after    on battery, and only if the owner wants it, the tablet closes as by its power key ("BaldurLeft") and then sleeps like a
//     the panel went dark             closed one. From there a touch does nothing any more, so it is off until somebody chooses it.
// A film or a call keeps the panel lit, and one that starts in the dark keeps macOS's display awake. With a monitor only the tablet's panel goes dark.
#pragma once
#include <stdbool.h>

enum { kIdleRestsAfter = 300 };             // seconds in the dark
enum { kIdleClosesAfter = 1800, kIdleClosesLooks = 30 };        // seconds
enum { kIdleLooks = 10 };                   // seconds: so long may a program wake the display while nobody is there; the same as with a closed lid

struct IdleClose { double next; };          // when to look again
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

// true: close now, unless something goes on (on the cable, a monitor, a program that keeps macOS awake): that costs questions to other programs, so it is asked
// every half minute. Closed already, the kernel says so again and nothing changes.
static inline bool idle_closes(struct IdleClose *c, double now, bool dark, double idle, long minutes, bool wanted) {
    if (!wanted || !dark || idle < (double)minutes * 60 + kIdleClosesAfter) { c->next = 0; return false; }
    if (now < c->next) return false;
    c->next = now + kIdleClosesLooks;
    return true;
}
