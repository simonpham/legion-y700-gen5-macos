// SPDX-License-Identifier: BSD-2-Clause-Patent
// How long the thread of the SOCCP's link (BaldurBattery.cpp: battery, charger, what is plugged in) rests between two looks. Pure logic.
#pragma once
#include <stdint.h>

namespace baldur_link {

constexpr uint32_t kAnswerMs = 10, kTalkMs = 50, kLitMs = 250, kDarkMs = 1000, kTalkForMs = 5000, kRungAnswerMs = 100, kRungMs = 1000;

// waiting: an answer is due. heardMs: how long ago the other side said something by itself, as when a cable comes: more follows, and it wants answers.
// monitors: somebody waits for a monitor being plugged in. dark: no display is lit; a cable that comes then is noticed a second later.
// rings: the other side has a doorbell that has rung before (baldur-bell=1), so all of that ends the rest by itself; the looks are only for a lost ring and our own wishes.
constexpr uint32_t pace(bool waiting, uint64_t heardMs, bool monitors, bool dark, bool rings = false)
{
    if (rings) return waiting ? kRungAnswerMs : kRungMs;
    if (waiting) return kAnswerMs;
    if (monitors && heardMs < kTalkForMs) return kTalkMs;
    if (dark) return kDarkMs;
    return monitors ? kTalkMs : kLitMs;
}

static_assert(pace(true, 0, true, true) == kAnswerMs && pace(true, 60000, false, true) == kAnswerMs);
static_assert(pace(false, 60000, true, false) == kTalkMs && pace(false, 60000, false, false) == kLitMs);
static_assert(pace(false, 100, true, true) == kTalkMs);         // a cable in the dark: the first word a second late, the rest at once
static_assert(pace(false, 60000, true, true) == kDarkMs && pace(false, 60000, false, true) == kDarkMs);

}  // namespace baldur_link
