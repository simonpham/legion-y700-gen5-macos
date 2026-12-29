// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of SleepLists.h against a controller that sends its lists when the last core goes and when it comes back.
#include <cstdio>
#include <cstdlib>
#include <map>
#include <string>
#include <vector>
#include "SleepLists.h"
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)
using namespace baldur_lists;

struct Controller {
    mutable std::vector<uint32_t> w = std::vector<uint32_t>(0x1000);
    mutable std::map<uint32_t, uint32_t> supply;        // what each address was last told
    mutable uint32_t stuck = 0;                         // a register that does not take a value
    mutable bool naked = false;                         // the sleeping list was on without the waking one
    QcomRscLayout l;

    explicit Controller(uint32_t version = 0x00040000) : l(qcom_rsc_layout(version))
    {
        w[0] = version, w[3] = 16u << 27 | 8u << 12;
        for (uint32_t slot = 0; slot < kEnd; ++slot) w[at(slot, l.status)] = 1;
    }
    uint32_t at(uint32_t slot, uint32_t reg, uint32_t command = 0) const { return (kSlotsAt + l.tcs_stride * slot + l.cmd_stride * command + reg) / 4; }
    uint32_t rd(uint32_t o) const { CHECK(!(o & 3) && o / 4 < w.size()); return w[o / 4]; }
    void wr(uint32_t o, uint32_t v) const
    {
        CHECK(!(o & 3) && o / 4 < w.size());
        CHECK(o / 4 >= at(kSleeping, 0));               // the drivers' own slots are never written
        if (o != stuck) w[o / 4] = v;
        naked = naked || (w[at(kSleeping, l.cmd_enable)] && !w[at(kWaking, l.cmd_enable)] && o / 4 == at(kSleeping, l.cmd_enable));
    }
    void send(uint32_t slot) const
    {
        for (uint32_t c = 0; c < 16; ++c)
            if (w[at(slot, l.cmd_enable)] >> c & 1) {
                supply[w[at(slot, l.cmd_addr, c)]] = w[at(slot, l.cmd_data, c)];
                w[at(slot, l.cmd_status, c)] = 1 | kIssued | (w[at(slot, l.cmd_msgid, c)] & kAnswer ? kCompleted : 0);
            }
    }
};

int main()
{
    const QcomRpmhAsked asked[] = {
        {0x50010, 0x63a10e84, 1}, {0x30080, 8, 1}, {0x50020, 0x60003fff, 1},    // a bus, a supply, a bus
        {0x50030, 0x60000001, 0}, {0x50034, 0x40000000, 1},                     // not acknowledged; taken back
    };
    Request r[kMost];
    CHECK(standing(asked, 5, r) == 2 && r[0].address == 0x50010 && r[0].value == 0x63a10e84 && r[1].address == 0x50020);
    CHECK(standing(asked, 0, r) == 0);
    QcomRpmhAsked many[20];
    for (uint32_t i = 0; i < 20; ++i) many[i] = {0x50000 + 4 * i, 0x60000001, 1};
    CHECK(standing(many, 20, r) == kMost);
    CHECK(standing(asked, 5, r) == 2);

    {   // the chip goes down and comes back, twice: both lists are sent each time, and the marks say so
        Controller c;
        c.supply = {{0x50010, 0x63a10e84}, {0x50020, 0x60003fff}};
        const auto before = c.supply;
        CHECK(!fill(c, r, r, 2) && !c.naked);
        CHECK(!marked(c, kSleeping, 2, kIssued) && !marked(c, kWaking, 2, kCompleted));     // nothing before the chip has slept
        for (unsigned n = 0; n < 2; ++n) {
            c.send(kSleeping);
            CHECK(c.supply == before);
            c.send(kWaking);
            CHECK(c.supply == before);
        }
        CHECK(marked(c, kSleeping, 2, kIssued) == 3 && marked(c, kSleeping, 2, kCompleted) == 0);
        CHECK(marked(c, kWaking, 2, kIssued) == 3 && marked(c, kWaking, 2, kCompleted) == 3);
        CHECK(clear(c, c.l));
        c.supply.clear(), c.send(kSleeping), c.send(kWaking);
        CHECK(c.supply.empty());                                                // nothing of it stays for the next sleep
    }
    {   // different values: away while the chip sleeps, back before a core runs
        Controller c;
        const Request away[] = {{0x50010, 0x40000000}, {0x50020, 0x40000000}};
        CHECK(!fill(c, away, r, 2));
        c.send(kSleeping);
        CHECK(c.supply[0x50010] == 0x40000000 && c.supply[0x50020] == 0x40000000);
        c.send(kWaking);
        CHECK(c.supply[0x50010] == 0x63a10e84 && c.supply[0x50020] == 0x60003fff);
    }
    const auto refused = [&](const char *why, auto change, unsigned count = 2) {
        Controller c;
        change(c);
        const auto was = c.w;
        const char *said = fill(c, r, r, count);
        CHECK(said && std::string(said) == why);
        return c.w == was;
    };
    CHECK(refused("a request is still under way", [](Controller &c) { c.w[c.at(1, c.l.cmd_enable)] = 1; }));
    CHECK(refused("a request is still under way", [](Controller &c) { c.w[c.at(2, c.l.status)] = 0; }));
    CHECK(refused("somebody else's requests are in them", [](Controller &c) { c.w[c.at(6, c.l.cmd_enable)] = 4; }));
    CHECK(refused("the controller has not the slots we know", [](Controller &c) { c.w[3] = 0xffffffff; }));
    CHECK(refused("the controller has not the slots we know", [](Controller &c) { c.w[3] = 16u << 27 | 6u << 12; }));
    for (const uint32_t version : {0x00020700u, 0x00030000u, 0x00040000u, 0x00040500u, 0x00050000u}) {     // the tablet's is not 3: log 105. Each with its own layout
        Controller c(version);
        CHECK(!fill(c, r, r, 2));
        c.send(kSleeping), c.send(kWaking);
        CHECK(marked(c, kSleeping, 2, kIssued) == 3 && marked(c, kWaking, 2, kCompleted) == 3 && c.supply[0x50010] == 0x63a10e84);
    }
    {   // only what is named goes, and what is not found takes nothing away
        Request away[kMost];
        CHECK(without(r, 2, {0x50020}, away) == 1 && away[0].value == r[0].value && away[1].address == 0x50020 && away[1].value == kCommit);
        CHECK(without(r, 2, {0}, away) == 0 && away[1].value == r[1].value);
        for (const char *name : kMayGo) CHECK(std::string(name) != "SN4" && std::string(name) != "CN0" && std::string(name).substr(0, 3) != "QUP");
    }
    CHECK(refused("more requests than a list has room for", [](Controller &c) { c.w[3] = 1u << 27 | 8u << 12; }));
    CHECK(refused("no request of ours to put there", [](Controller &) {}, 0));
    // a register that does not take its value: neither list stays on
    for (const auto &[slot, reg] : {std::pair{kWaking, 0x38u}, {kSleeping, 0x3cu}, {kWaking, 0x2cu}, {kSleeping, 0x2cu}}) {
        Controller c;
        c.stuck = c.at(slot, reg) * 4;
        const char *said = fill(c, r, r, 2);
        CHECK(said && std::string(said) == "they do not read back as written" && !c.naked);
        CHECK(!c.w[c.at(kSleeping, c.l.cmd_enable)] && !c.w[c.at(kWaking, c.l.cmd_enable)]);
    }
    std::puts("sleep lists: all right");
}
