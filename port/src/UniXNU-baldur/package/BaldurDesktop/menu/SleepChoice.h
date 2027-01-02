// SPDX-License-Identifier: BSD-2-Clause-Patent
// How long a closed tablet waits before the whole chip sleeps (debug.baldur_sleep_after, package/BaldurIdle/BaldurSleep.cpp): the owner's choice in Y700.app.
// The kernel forgets it at every restart and begins with the boot line's (baldur-sleep-dark). So the choice is told once after each start, and only if
// there is one. What the menu shows is always the kernel's own number.
#pragma once
#include <stdbool.h>
#include "KernelSwitch.h"

static const uint32_t kSleepChoices[] = {60, 600, 1800, 0};         // seconds; 0: never
enum { kSleepChoiceCount = sizeof kSleepChoices / sizeof kSleepChoices[0], kSleepLongest = 24 * 3600 };
enum { kSleepSwitchBy = 300 };                                      // seconds after the start: the kernel's drivers come one after the other, this one is there long before

static inline int sleep_after(void) { return kernel_switch("baldur_sleep_after", kSleepLongest); }        // -1: this kernel does not sleep
static inline int sleep_choose(uint32_t seconds) { return kernel_switch_set("baldur_sleep_after", seconds); }

// Asked again and again until it is true: nothing is left to tell. KEPT: what the owner once chose, below 0: never chosen. UP: seconds since the start.
static inline bool sleep_told(long kept, double up) {
    if (kept < 0 || kept > kSleepLongest) return true;
    if (sleep_after() >= 0 && sleep_choose((uint32_t)kept) == 0) return true;
    return up >= kSleepSwitchBy;                                    // a kernel without the sleep: no reason to ask for ever
}
