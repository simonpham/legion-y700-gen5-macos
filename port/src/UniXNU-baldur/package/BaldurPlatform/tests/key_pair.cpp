// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test: c++ -std=c++17 -Wall -Wextra -fsanitize=address,undefined -I.. key_pair.cpp -o key_pair && ./key_pair
// Both rules in a row, as BaldurButtons.cpp runs them, at its 20 ms.
#include <cstdio>
#include <cstdlib>
#include <initializer_list>
#include "KeyPair.h"
using namespace baldur_buttons;
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)

struct Run {
    KeyPair pair;
    PowerKey key;
    uint64_t now = 1000;
    bool on = true;
    unsigned pictures = 0, shorts = 0, longs = 0, powerMs = 0, downMs = 0, upMs = 0, downs = 0;
    uint64_t downAt = 0;
    bool was = false;
    Run &hold(uint8_t keys, unsigned ms)
    {
        for (unsigned t = 0; t < ms; t += 20, now += 20) {
            const auto step = pair.update(keys, on, now);
            if (step.picture) ++pictures, key.forget();
            const auto act = key.update(step.keys & kPower, now);
            shorts += act == PowerKey::Act::Short;
            longs += act == PowerKey::Act::Long;
            powerMs += key.reported() ? 20 : 0;
            upMs += step.keys & kVolumeUp ? 20 : 0;
            const bool is = step.keys & kVolumeDown;
            downMs += is ? 20 : 0;
            if (is && !was) ++downs, downAt = now;
            was = is;
        }
        return *this;
    }
    bool quiet() const {return !shorts && !longs && !powerMs && !downMs && !upMs;}
};

int main()
{
    // Together, whichever came first and whichever goes first: one picture, and nobody hears of the keys.
    for (const uint8_t first : {kPower, kVolumeDown, kPictureKeys})
        for (const uint8_t last : {kPower, kVolumeDown, uint8_t(0)})
            for (const unsigned apart : {20u, 80u, 140u}) {
                Run r;
                r.hold(0, 100).hold(first, apart).hold(kPictureKeys, 300).hold(last, 200).hold(0, 500);
                CHECK(r.pictures == 1 && r.quiet());
                r.hold(kPictureKeys, 200).hold(0, 200);                     // and the next one
                CHECK(r.pictures == 2 && r.quiet());
            }
    {   // Volume down alone: a little later, and then as long as the finger stays.
        Run r;
        const uint64_t began = r.now;
        r.hold(kVolumeDown, 1000).hold(0, 200);
        CHECK(r.downs == 1 && r.downAt - began >= kTogetherMs && r.downAt - began <= kTogetherMs + 20 && r.downMs >= 820 && !r.pictures && !r.powerMs);
    }
    {   // A quick one is not lost, and is one press. Three in a row are three.
        Run r;
        r.hold(kVolumeDown, 60).hold(0, 100).hold(kVolumeDown, 20).hold(0, 40).hold(kVolumeDown, 100).hold(0, 100);
        CHECK(r.downs == 3 && r.downMs == 60 && !r.pictures);
    }
    {   // The other keys as ever: volume up at once, power short and long.
        Run r;
        r.hold(kVolumeUp, 200).hold(0, 100).hold(kPower, 300).hold(0, 100);
        CHECK(r.upMs == 200 && r.shorts == 1 && !r.longs && !r.downMs && !r.pictures);
        r.hold(kPower, 1200).hold(0, 500);
        CHECK(r.longs == 1 && r.shorts == 1 && r.powerMs >= kReportMs);
    }
    {   // Not together: power is held and the volume changed with it.
        Run r;
        r.hold(kPower, 300).hold(kPictureKeys, 200).hold(kPower, 100).hold(0, 100);
        CHECK(!r.pictures && r.downMs == 200 && r.shorts == 1);
        Run q;
        q.hold(kVolumeDown, 400).hold(kPictureKeys, 200).hold(0, 100);
        CHECK(!q.pictures && q.downs == 1 && q.shorts == 1);
    }
    for (const uint8_t last : {kPower, kVolumeDown, uint8_t(0)}) {          // both held on: macOS's window, as with power alone, and no picture on the way to a forced restart
        Run r;
        r.hold(kPictureKeys, 1500).hold(last, 300).hold(0, 600);
        CHECK(!r.pictures && r.longs == 1 && !r.shorts && !r.downMs && r.powerMs >= kReportMs);
    }
    {   // In the dark, or switched off: nothing is held back.
        Run r;
        r.on = false;
        r.hold(kPictureKeys, 300).hold(0, 100).hold(kVolumeDown, 60).hold(0, 100);
        CHECK(!r.pictures && r.shorts == 1 && r.downs == 2 && r.downMs == 360);
    }
    for (const uint8_t held : {kVolumeDown, kPictureKeys}) {                // it gets dark under the fingers (a cover): no picture, and every key is let go
        Run r;
        r.hold(held, 100);
        r.on = false;
        r.hold(held, 200).hold(0, 600);
        CHECK(!r.pictures && !r.was && !r.key.busy());
        r.on = true;
        r.hold(kPictureKeys, 200).hold(0, 100);
        CHECK(r.pictures == 1);
    }
    {   // A third key: no picture.
        Run r;
        r.hold(kPictureKeys, 100).hold(kPictureKeys | kVolumeUp, 100).hold(0, 100);
        CHECK(!r.pictures && !r.downMs);
    }
    std::puts("all passed");
}
