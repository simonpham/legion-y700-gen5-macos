// SPDX-License-Identifier: BSD-2-Clause-Patent
// PanelHold.cpp with the sensor and baldur-rotated at the very same moment, on two real processors: whatever the order, the picture ends up the right way round.
// Each side writes what it knows and then reads what the other one knows. With release and acquire alone the read may overtake the write (the compiler
// makes LDAPR of it), and then both decide by what was true before.
//   xcrun clang++ -std=c++20 -O2 -march=armv8.5-a -DBALDUR_HOLD_API -Ipackage/BaldurGopDisplay/tests/stub_hold package/BaldurGopDisplay/tests/panel_hold_race.cpp -o /tmp/race && /tmp/race
#include <atomic>
#include <cstdio>
#include <cstring>
#include <thread>
#include "../PanelHold.cpp"

static std::atomic<uint32_t> driver {90}, turn {0}, done {0};
extern "C" int PE_parse_boot_argn(const char *, void *out, int) {const uint32_t one = 1; memcpy(out, &one, 4); return 1;}
extern "C" void testLog(const char *, ...) {}
extern "C" uint32_t baldur_panel_turn(void) {return driver;}
extern "C" bool baldur_panel_turns_by_sensor(void) {return true;}
extern "C" void baldur_panel_turn_request(uint32_t to, bool) {driver = to;}

int main()
{
    constexpr uint32_t kRounds = 3000000;
    static OSNumber angle[4] = {OSNumber(0), OSNumber(90), OSNumber(180), OSNumber(270)};
    static OSDictionary said[4];
    for (int i = 0; i < 4; ++i) said[i].all["BaldurDesktop"] = &angle[i];
    (void)baldur_panel_portrait();
    std::thread tool([&] {
        for (uint32_t i = 1; i <= kRounds; ++i) {
            while (turn.load() != i) {}
            (void)baldur_panel_hold_told(&said[(i & 1) * 2]);           // macOS turns the desktop over, and back in the next round
            done.store(i);
        }
    });
    uint32_t wrong = 0;
    for (uint32_t i = 1; i <= kRounds; ++i) {
        turn.store(i);
        for (volatile uint32_t k = 0; k < (i * 7 & 63); k = k + 1) {}   // not always at the same distance
        baldur_panel_held((i >> 1 & 1) * 180 + 90);                     // turned over every other round
        while (done.load() != i) {}
        const uint32_t needed = baldur_hold::turnFor(held(), baldur_panel_desktop());
        wrong += needed && needed != driver.load();
    }
    tool.join();
    printf("panel_hold_race: %u of %u rounds ended the wrong way up\n", wrong, kRounds);
    return wrong != 0;
}
