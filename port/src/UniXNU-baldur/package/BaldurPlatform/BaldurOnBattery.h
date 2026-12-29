// SPDX-License-Identifier: BSD-2-Clause-Patent
// The charger's input held off for some minutes, so that the tablet runs on its battery although a cable is attached: the only way to measure what it
// takes while it hangs on the computer that measures. sysctl debug.baldur_on_battery=<seconds>. Pure logic without a kernel call; BaldurBattery.cpp sends.
//
// The message is what Android's input_suspend sends here (qti_battery_charger.ko, input_suspend_store): 0x61 {0, 27, 0 or 1}, and 0x60 asks for it.
// The SOCCP keeps what it was told, also over a restart, so a tablet left like that would run empty on its cable. Therefore:
//   - at most kLongest seconds, never below kLeast percent or with an unknown charge, and it ends by itself for each of these reasons;
//   - what the firmware says is asked for once when the channel is new: a hold that nobody remembers is taken back;
//   - on the way to a restart BaldurBattery.cpp sends kGoOn when told() is true;
//   - giving back is tried until it is confirmed.
#pragma once
#include <stdint.h>
#include "BaldurCharge.h"

namespace baldur_on_battery {

using baldur_charge::Request;
constexpr uint32_t kOpGet = 0x60, kOpSet = 0x61, kIdHold = 27, kLongest = 1200;
constexpr int32_t kLeast = 30;
constexpr uint64_t kRetryMs = 2000;
constexpr Request kAsk = {kOpGet, {0, kIdHold, 0}}, kGoOn = {kOpSet, {0, kIdHold, 0}}, kHold = {kOpSet, {0, kIdHold, 1}};

enum class Event : uint8_t {None, Holding, Over, Failed, NotHere, Found};

struct Keeper {
    int32_t is = -1;                                    // what the firmware has: -1 not known, 0 the charger feeds, 1 held off
    int32_t percent = -1;
    uint64_t untilMs = 0;                               // held off until then; 0: not wanted
    bool unsupported = false;
    enum Step : uint8_t {Idle, Ask, Set} step = Idle;
    int32_t goal = 0;
    uint64_t notBeforeMs = 0;
    unsigned refused = 0;

    void restart() { step = Idle, is = -1; }            // the channel is new
    void reading(int32_t charge) { percent = charge; }
    bool allowed() const { return percent >= kLeast; }
    // 0 seconds end it. False: not with this charge, not this long, not with this firmware.
    bool ask(uint32_t seconds, uint64_t ms)
    {
        if (seconds > kLongest || (seconds && (!allowed() || unsupported))) return false;
        untilMs = seconds ? ms + seconds * 1000ull : 0;
        return true;
    }
    bool wanted(uint64_t ms) const { return untilMs && ms < untilMs && allowed(); }
    uint32_t left(uint64_t ms) const { return wanted(ms) ? uint32_t((untilMs - ms + 999) / 1000) : 0; }
    bool told() const { return is == 1 || (step == Set && goal); }

    bool next(uint64_t ms, Request *out)
    {
        if (unsupported) return false;
        if (step == Idle) {
            if (untilMs && !wanted(ms)) untilMs = 0;    // over is over: a charge that rises again does not bring it back
            if (ms < notBeforeMs) return false;
            if (is < 0) step = Ask;
            else if (is != int32_t(wanted(ms))) step = Set, goal = wanted(ms);
            else return false;
        }
        *out = step == Ask ? kAsk : goal ? kHold : kGoOn;
        return true;
    }
    Event answered(bool ok, int32_t value, uint64_t ms)
    {
        const Step s = step;
        step = Idle;
        if (s == Idle) return Event::None;
        if (!ok) {
            notBeforeMs = ms + kRetryMs;
            if (s == Set && goal) untilMs = 0;          // refused or lost: it may still have been taken, so the next step gives it back
            if (s == Set) is = 1;
            if (s == Ask && ++refused >= 3) return unsupported = true, Event::NotHere;
            return s == Set ? Event::Failed : Event::None;
        }
        refused = 0;
        if (s == Ask) return is = value ? 1 : 0, is && !untilMs ? Event::Found : Event::None;
        is = goal;
        return goal ? Event::Holding : Event::Over;
    }
};

}  // namespace baldur_on_battery
