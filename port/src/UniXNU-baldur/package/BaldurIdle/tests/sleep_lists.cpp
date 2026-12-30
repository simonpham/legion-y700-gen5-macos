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

static void aWitness()
{
    Lists l = {{{0x50010, 1}}, {{0x50010, 1}}, 1, 0};
    CHECK(!witness(0, 0x61000400, 0x6119e3b3, l) && l.count == 1);                              // the memory's driver does not lead it
    CHECK(witness(0x50000, 0x61000400, 0x6119e3b3, l) && l.count == 2);
    CHECK(l.asleep[1].address == 0x50000 && l.asleep[1].value == 0x61000400 && l.waking[1].address == 0x50000 && l.waking[1].value == 0x6119e3b3);
    CHECK(l.waking[0].value == 1 && l.asleep[0].value == 1);
    l.count = kMost;
    CHECK(!witness(0x50000, 1, 2, l) && l.count == kMost);
    CHECK(said(547, 3187) == Said::Sent && said(2092, 3194) == Said::Sent && said(547, 547) == Said::Nothing && said(547, 2092) == Said::Nothing);
    CHECK(said(3187, 3187) == Said::Unclear && said(0, 3187) == Said::Unclear && said(547, 0) == Said::Unclear);
}

static void theLab()
{
    Tries t;
    CHECK(!parse("", t) && !t.count && !parse("  ", t) && !t.count);
    CHECK(!parse("SN0:0 xo.lvl:0:3  MC0:61000400", t) && t.count == 3);
    CHECK(std::string(t.all[0].name) == "SN0" && !t.all[0].asleep && !t.all[0].given);
    CHECK(std::string(t.all[1].name) == "xo.lvl" && t.all[1].given && t.all[1].awake == 3 && t.all[2].asleep == 0x61000400);
    for (const char *bad : {"SN0", "SN0:", ":0", "SN0:g", "SN0:0:", "SN0:0,MC0:0", "SN0:0:1:2", "ninechars:0", "SN0:123456789", "SN0:0 MC0"}) CHECK(parse(bad, t) && !t.count);
    std::string many;
    for (unsigned i = 0; i < kTries; ++i) many += "SN0:0 ";
    CHECK(!parse(many.c_str(), t) && t.count == kTries && parse((many + "SN0:0").c_str(), t) && !t.count);

    // Our own bus is in the lists already, a supply of ours and one that nobody knows are not; the boot program's word comes with the try.
    const uint32_t kOurs = 0x50010, kSupply = 0x30080, kNobody = 0x50014, kBoot = 0x50018;
    QcomRpmhAsked asked[3] = {};
    asked[0].address = kOurs, asked[0].value = 0x60000001, asked[0].acknowledged = true;
    asked[1].address = kSupply, asked[1].value = 3, asked[1].acknowledged = true;
    asked[2].address = 0x30090, asked[2].value = 5;                                             // never answered
    const Found none[kGoing] = {};
    Lists l;
    compose(asked, 3, none, 1, l);
    CHECK(l.count == 1 && l.taken == 0);
    CHECK(!parse("a:0 b:0 c:0 d:0 e:0 f:0", t));
    t.all[0].address = kOurs, t.all[1].address = kSupply, t.all[2].address = kNobody, t.all[3].address = kBoot, t.all[3].given = true, t.all[3].awake = 0x60488001;
    t.all[4].address = 0x30090;                                                                 // f: no such name
    CHECK(apply(t, asked, 3, l) == 3 && l.count == 3 && l.taken == 3);
    CHECK(l.asleep[0].address == kOurs && l.asleep[0].value == kCommit && l.waking[0].value == 0x60000001);
    CHECK(l.asleep[1].address == kSupply && l.asleep[1].value == 0 && l.waking[1].value == 3);  // a supply has no commit bit
    CHECK(l.asleep[2].address == kBoot && l.asleep[2].value == kCommit && l.waking[2].value == 0x60488001);
    l.count = kMost;
    CHECK(!parse("a:0:1", t) && (t.all[0].address = 0x50099, !apply(t, asked, 3, l)) && l.count == kMost);
}

static unsigned going(const char *name)
{
    for (unsigned g = 0; g < kGoing; ++g) if (std::string(kMayGo[g].name) == name) return g;
    std::exit(1);
}

// Everything goes that may, and comes back as it stood: our memory's words, the boot program's, and the crystal, which nobody may have asked for.
static void theLastStage()
{
    CHECK(!last({true, true, true, true, true, true, true}));
    for (unsigned n = 0; n < 7; ++n) CHECK(last({n != 0, n != 1, n != 2, n != 3, n != 4, n != 5, n != 6}));      // one that does not rest is enough
    Found found[kGoing] = {};
    for (unsigned g = 0; g < kGoing; ++g) found[g].address = (kMayGo[g].awake ? 0x30000 : 0x50000) + 4 * g;
    const unsigned mc0 = going("MC0"), sh0 = going("SH0"), sn0 = going("SN0"), xo = going("xo.lvl");
    found[sn0].left = 0x60488001, found[mc0].left = 0x60000001;
    const QcomRpmhAsked ours[] = {{found[mc0].address, 0x61000400, 1}, {found[sh0].address, 0x61000400, 1}, {0x30099, 8, 1}};
    Lists l;
    compose(ours, 3, found, 3, l);
    CHECK(l.count == 2 && !l.taken);                                    // not a stage too early
    compose(ours, 3, found, kLast, l);
    CHECK(l.count == 4 && l.taken == 4);
    std::map<uint32_t, uint32_t> down, up;
    for (unsigned n = 0; n < l.count; ++n) down[l.asleep[n].address] = l.asleep[n].value, up[l.waking[n].address] = l.waking[n].value;
    CHECK(down[found[mc0].address] == kCommit && down[found[sh0].address] == kCommit && down[found[sn0].address] == kCommit && down.at(found[xo].address) == 0);
    CHECK(up[found[mc0].address] == 0x61000400 && up[found[sh0].address] == 0x61000400 && up[found[sn0].address] == 0x60488001 && up[found[xo].address] == 3);
    CHECK(!down.count(0x30099));                                        // the display's supply stays
    const QcomRpmhAsked crystal[] = {{found[xo].address, 2, 1}};
    compose(crystal, 1, found, kLast, l);
    CHECK(l.count == 3 && l.waking[l.count - 1].value == 2);            // as we asked for it
    const QcomRpmhAsked silent[] = {{found[xo].address, 2, 0}};
    compose(silent, 1, found, kLast, l);
    CHECK(l.count == 2);                                                // no answer yet: nobody knows how it stands
}

int main()
{
    aWitness();
    theLab();
    for (const Going &g : kMayGo) {                                                             // never: the main supply's, the serial buses', the charger's processor's
        const std::string name = g.name;
        CHECK(name != "SN4" && name != "mmcx.lvl" && name != "cx.lvl" && g.stage >= 2 && g.stage <= kStages);
        if (name == "SN0" || name == "SH0" || name == "MC0" || name == "ACV" || name == "xo.lvl" || name.substr(0, 3) == "QUP") CHECK(g.stage == kLast);
        CHECK((g.awake != 0) == (name.find(".lvl") != std::string::npos));
    }
    theLastStage();
    const QcomRpmhAsked asked[] = {
        {0x50010, 0x63a10e84, 1}, {0x30080, 8, 1}, {0x50020, 0x60003fff, 1},    // a bus, a supply, a bus
        {0x50030, 0x60000001, 0}, {0x50034, 0x40000000, 1},                     // not acknowledged; taken back
    };
    const unsigned lp0 = going("LP0"), mm0 = going("MM0"), cn0 = going("CN0");
    Found found[kGoing] = {};
    found[lp0] = {0x50020, 0x20001111}, found[mm0] = {0x50040, 0x226b109f}, found[cn0] = {0x50034, 0x60000001};
    Lists l;
    compose(asked, 5, found, 1, l);                                             // stage 1: what we asked for, the same in both
    CHECK(l.count == 2 && !l.taken && l.asleep[0].address == 0x50010 && l.asleep[0].value == 0x63a10e84 && l.waking[1].address == 0x50020);
    CHECK(l.asleep[1].value == 0x60003fff && l.waking[1].value == 0x60003fff);
    compose(asked, 5, found, 2, l);                                             // stage 2: the sound block's goes, and comes back as WE asked for it
    CHECK(l.count == 2 && l.taken == 1 && l.asleep[0].value == 0x63a10e84 && l.asleep[1].value == kCommit && l.waking[1].value == 0x60003fff);
    compose(asked, 5, found, 3, l);                                             // stage 3: the boot program's too; not the one that we have asked for since
    CHECK(l.count == 3 && l.taken == 2 && l.asleep[2].address == 0x50040 && l.asleep[2].value == kCommit && l.waking[2].value == (0x226b109f | kCommit));
    found[mm0].left = 0x40000000;                                               // nothing stands there: nothing to take, and nothing to give
    compose(asked, 5, found, 3, l);
    CHECK(l.count == 2);
    compose(asked, 0, found, 1, l);
    CHECK(!l.count);
    const Found nowhere[kGoing] = {};
    compose(asked, 5, nowhere, 3, l);                                           // what is not found takes nothing away
    CHECK(l.count == 2 && !l.taken);
    QcomRpmhAsked many[20];
    for (uint32_t i = 0; i < 20; ++i) many[i] = {0x50000 + 4 * i, 0x60000001, 1};
    found[mm0].left = 0x226b109f, found[mm0].address = 0x5f000;
    compose(many, 20, found, 3, l);
    CHECK(l.count == kMost);

    Lists r;
    compose(asked, 5, found, 1, r);
    {   // the chip goes down and comes back, twice: both lists are sent each time, and the marks say so
        Controller c;
        c.supply = {{0x50010, 0x63a10e84}, {0x50020, 0x60003fff}};
        const auto before = c.supply;
        CHECK(!fill(c, r) && !c.naked);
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
        Lists away = r;
        for (Request &a : away.asleep) a.value = kCommit;
        CHECK(!fill(c, away));
        c.send(kSleeping);
        CHECK(c.supply[0x50010] == 0x40000000 && c.supply[0x50020] == 0x40000000);
        c.send(kWaking);
        CHECK(c.supply[0x50010] == 0x63a10e84 && c.supply[0x50020] == 0x60003fff);
    }
    const auto refused = [&](const char *why, auto change, unsigned count = 2) {
        Controller c;
        Lists some = r;
        some.count = count;
        change(c);
        const auto was = c.w;
        const char *said = fill(c, some);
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
        CHECK(!fill(c, r));
        c.send(kSleeping), c.send(kWaking);
        CHECK(marked(c, kSleeping, 2, kIssued) == 3 && marked(c, kWaking, 2, kCompleted) == 3 && c.supply[0x50010] == 0x63a10e84);
    }
    CHECK(refused("more requests than a list has room for", [](Controller &c) { c.w[3] = 1u << 27 | 8u << 12; }));
    CHECK(refused("no request of ours to put there", [](Controller &) {}, 0));
    // a register that does not take its value: neither list stays on
    for (const auto &[slot, reg] : {std::pair{kWaking, 0x38u}, {kSleeping, 0x3cu}, {kWaking, 0x2cu}, {kSleeping, 0x2cu}}) {
        Controller c;
        c.stuck = c.at(slot, reg) * 4;
        const char *said = fill(c, r);
        CHECK(said && std::string(said) == "they do not read back as written" && !c.naked);
        CHECK(!c.w[c.at(kSleeping, c.l.cmd_enable)] && !c.w[c.at(kWaking, c.l.cmd_enable)]);
    }
    std::puts("sleep lists: all right");
}
