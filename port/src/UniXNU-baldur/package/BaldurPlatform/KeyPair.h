// SPDX-License-Identifier: BSD-2-Clause-Patent
// Power and volume down pressed together and let go: a picture of the screen, as on every Android tablet. Stands between the debounced keys and
// PowerKey.h. No kernel headers: tests/key_pair.cpp runs this.
//
// Together means within kTogetherMs of each other, Android's own number. So volume down alone is passed on that much later, or when it is let go. The
// picture is taken at the release, because both keys held on are something else: macOS's window after PowerKey's 0.9 s, and the chip's own restart
// after that. In the dark the keys keep their own work: power lights the screen. The idea is yzddmr6's (onepluspad-2pro-macos 99d2b9a).
#pragma once
#include "PowerKey.h"

namespace baldur_buttons {

constexpr uint8_t kPower = 1u << 0, kVolumeUp = 1u << 1, kVolumeDown = 1u << 2;     // as in the report to macOS
constexpr uint8_t kPictureKeys = kPower | kVolumeDown;
constexpr uint32_t kTogetherMs = 150;

class KeyPair {
    // Up: no key is down. Over: one of the two is still down, too late for a picture. Done: the picture is taken. The last three until all keys are up.
    enum : uint8_t {Up, Volume, Power, Both, Over, Done, Own} state_ = Up;
    uint64_t first_ = 0, power_ = 0;

public:
    struct Step {
        uint8_t keys;       // what is left for the report and for PowerKey
        bool picture;       // and PowerKey forgets the press
    };

    // ON: the switch is on and the screen is lit.
    Step update(uint8_t down, bool on, uint64_t now)
    {
        bool picture = false, tap = false;
        const bool pair = down == kPictureKeys;
        switch (state_) {
        case Up:
            first_ = power_ = now;
            if (down) state_ = !on ? Own : pair ? Both : down == kVolumeDown ? Volume : down == kPower ? Power : Own;
            break;
        case Volume:
            if (on && down == kVolumeDown && now - first_ < kTogetherMs) break;
            tap = !(down & kVolumeDown);
            power_ = now;
            state_ = on && pair && now - first_ <= kTogetherMs ? Both : Own;
            break;
        case Power:
            if (down != kPower) state_ = on && pair && now - first_ <= kTogetherMs ? Both : Own;
            break;
        case Both:
            if (pair && on) break;
            picture = on && !(down & ~kPictureKeys) && now - power_ < kLongPressMs;
            state_ = picture ? Done : Over;
            break;
        case Over: case Done: case Own:
            break;
        }
        const uint8_t kept = state_ == Done ? kPictureKeys : state_ == Volume || state_ == Both || state_ == Over ? kVolumeDown : uint8_t(0);
        if (!down) state_ = Up;
        return {uint8_t((down & ~kept) | (tap ? kVolumeDown : 0)), picture};
    }
};

}  // namespace baldur_buttons
