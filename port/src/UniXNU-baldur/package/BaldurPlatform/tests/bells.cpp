// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of Bells.h and of the pace of a link with a doorbell.
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <set>
#include "../Bells.h"
#include "../LinkPace.h"
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)
using namespace baldur_bell;

struct Chip {                                                       // the first of what is pending is shown until it is cleared; what is not let through does not show
    mutable std::deque<uint32_t> pending;
    mutable std::set<uint32_t> through;
    bool stuck = false;
    uint32_t rd(uint32_t at) const
    {
        CHECK(at == kReceived);
        for (uint32_t p : pending) if (through.count(p)) return p;
        return kNobody;
    }
    void wr(uint32_t at, uint32_t v) const
    {
        if (at == kEnable) through.insert(v);
        else if (at == kDisable) through.erase(v);
        else if (at == kClear) { if (!stuck) for (auto i = pending.begin(); i != pending.end(); ++i) if (*i == v) { pending.erase(i); break; } }
        else CHECK(!"another register");
    }
};

int main()
{
    Chip chip;
    Bells<2> bells = {};
    unsigned sound = 0, battery = 0;
    const auto tell = [](void *news) { ++*static_cast<unsigned *>(news); };
    CHECK(ring(13, 2) == 0xd0002);
    CHECK(bells.listen(chip, 3, 1 << 0 | 1 << 2, &sound) && bells.listen(chip, 13, 1 << 0, &battery));
    CHECK(chip.through == (std::set<uint32_t>{0x30000, 0x30002, 0xd0000}));
    CHECK(!bells.listen(chip, 5, 1, &battery) && chip.through.size() == 3);                 // no room
    chip.pending = {0x30000, 0xd0000, 0x30002, 0x30000};
    bells.answer(chip, tell);
    CHECK(chip.pending.empty() && sound == 3 && battery == 1 && bells.rang(3) == 3 && bells.rang(13) == 1 && !bells.rang(5) && !bells.strangers);
    chip.through.insert(0x20001);                                   // the boot program let the modem through: told once, then switched off
    chip.pending = {0x20001, 0x20001, 0xd0000};
    bells.answer(chip, tell);
    CHECK(bells.strangers == 1 && !chip.through.count(0x20001) && battery == 2 && !bells.stuck);
    chip.stuck = true;                                              // a ring that cannot be cleared does not hold the core for ever
    bells.answer(chip, tell);
    chip.pending = {0x30000};
    bells.answer(chip, tell);
    CHECK(bells.stuck == 1);
    bells.off(chip);
    CHECK(chip.through.empty());
    Bells<4> twice = {};
    CHECK(twice.listen(chip, 3, 1, &sound) && !twice.listen(chip, 3, 3, &sound) && twice.listen(chip, 3, 2, &sound) && !twice.listen(chip, 3, 0, &sound));

    // With a doorbell nobody looks often: an answer rings, and so does a cable.
    using namespace baldur_link;
    CHECK(pace(false, 60000, true, false, false) == kTalkMs && pace(false, 60000, true, false, true) >= 1000);
    CHECK(pace(true, 0, true, false, false) == kAnswerMs && pace(true, 0, true, false, true) >= 50 && pace(true, 0, true, false, true) <= 200);
    for (const bool dark : {false, true}) CHECK(pace(false, 100, true, dark, true) >= pace(false, 100, true, dark, false));
    std::puts("bells: ok");
    return 0;
}
