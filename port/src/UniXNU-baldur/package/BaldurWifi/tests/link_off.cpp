// SPDX-License-Identifier: BSD-2-Clause-Patent
// LinkOff.h against a machine that objects to what would stop the real one: a register behind a clock that is gone, a power domain that goes at all, a way
// to the memory that ends before its clocks, a PHY's clock that ends while it is still used.
#include "../LinkOff.h"
#include <cstdio>
#include <map>
#include <string>
using namespace baldur_link;

static unsigned checks, bad;
#define CHECK(what) (++checks, (what) ? (void)0 : (void)(++bad, printf("line %d: %s\n", __LINE__, #what)))

constexpr uint32_t kOthersA = 1u << 3, kOthersB = 0x04000080u, kOthersC = 1u, kOtherDomain = 1u << 1;   // audio, haptics, the card reader, PCIe 1

struct Machine {
    std::map<uint32_t, uint32_t> words[7];
    bool path = true, reset = false, chip = true, linkAnswers = true, meddler = false;
    uint32_t kept = 0;
    unsigned waited = 0;
    std::string did;
    Machine()
    {
        words[Votes] = {{kVotesA, kVotesABits | kOthersA}, {kVotesB, kVotesBBits | kPipeVote | kOthersB}, {kVotesC, kVotesCBits | kOthersC}, {kDomainVotes, kOtherDomain}};
        words[Gcc] = {{kCoreDomain, 0xfa22f800}, {kPhyDomain, 0xfa222800}, {kPipeSource, 0}};     // as the way up leaves them
        words[Tcsr] = {{kReferenceClock, 0x11}};
        words[Parf] = {{kParfLtssm, 1u << 8 | 0x11}, {kParfPhyCtrl, 0x100}};
        words[Phy] = {{kPhyStart, 3}, {kPhySoftReset, 0}, {kPhyPowerDown, 1}};
        words[Dbi] = {{kElbiControl, 0}};
        words[Atu] = {{0x004, 1u << 31}, {0x204, 1u << 31}};
    }
    bool clocks() { return (words[Votes][kVotesB] & kVotesBBits) == kVotesBBits && (words[Votes][kVotesA] & kVotesABits) == kVotesABits; }
    bool domain(uint32_t at) { return words[Gcc][at] >> 31; }
    void reachable(Area area)
    {
        if (area == Parf || area == Phy || area == Dbi || area == Atu) CHECK(clocks() && domain(kCoreDomain) && domain(kPhyDomain));
    }
    uint32_t read(Area area, uint32_t at)
    {
        reachable(area);
        CHECK(words[area].count(at));
        return words[area][at];
    }
    void write(Area area, uint32_t at, uint32_t value)
    {
        reachable(area);
        CHECK(words[area].count(at));
        const uint32_t before = words[area][at];
        words[area][at] = value;
        if (area == Dbi && at == kElbiControl) {
            CHECK(!reset && chip && value == (before ? 0 : kElbiTurnOff));
            did += value ? "turn-off " : "order-back ";
            if (value && linkAnswers) words[Parf][kParfLtssm] = 1u << 8 | kStateL2;
        }
        if (area == Parf && at == kParfLtssm && !(value & 1u << 8)) did += "training-off ";
        if (area == Phy && at == kPhyStart) CHECK(value == 0 && (words[Gcc][kPipeSource] & 3) == 2);
        if (area == Votes && at == kVotesA) CHECK((value & ~kVotesABits) == kOthersA && bool(value & kMemoryClocks) == bool(kept & KeepMemoryClocks));
        if (area == Votes && at == kVotesB) CHECK((value & ~(kVotesBBits | kPipeVote)) == kOthersB);
        if (area == Votes && at == kVotesC) {
            CHECK((value & ~kVotesCBits) == kOthersC);
            did += "clocks ";
            if (meddler) words[Votes][kVotesB] |= 1u << 5;      // a driver without a lock writes back what it had read before
        }
        CHECK(!(area == Votes && at == kDomainVotes) && !(area == Gcc && at != kPipeSource));     // the domains: once off, the way back stops the machine
        if (area == Tcsr) CHECK(value == 0x10);
    }
    void line(Line line, bool high)
    {
        CHECK(!high);
        if (line == EndpointReset) reset = true, did += "reset ";
        else CHECK(reset), chip = false, did += "chip ";
    }
    void memoryPath(bool on)
    {
        CHECK(!on && !(words[Votes][kVotesB] & (kVotesBBits | kPipeVote)));
        path = on;
        did += "path ";
    }
    void wait(uint32_t microseconds) { waited += microseconds; }
};

int main()
{
    {
        Machine m;
        LinkOff<Machine> off(m);
        CHECK(off.run(true) && off.restedFirst && off.votesGone && m.domain(kCoreDomain) && m.domain(kPhyDomain));
        CHECK(m.did == "turn-off order-back training-off reset chip clocks path ");
        CHECK(!m.words[Dbi][kElbiControl]);                     // still there, the port sends it over the next link, and that sleeps before the first read
    }
    {   // an endpoint that does not answer is switched off all the same, after 10 ms
        Machine m;
        m.linkAnswers = false;
        LinkOff<Machine> off(m);
        CHECK(off.run(true) && !off.restedFirst && off.polls == 10 && off.state == kStateL0 && m.waited < 13000 && !m.words[Dbi][kElbiControl]);
    }
    {   // no link: nothing is sent over it
        Machine m;
        LinkOff<Machine> off(m);
        CHECK(off.run(false) && m.did == "training-off reset chip clocks path ");
    }
    {   // a vote that is back: the way to the memory stays
        Machine m;
        m.meddler = true;
        LinkOff<Machine> off(m);
        CHECK(!off.run(true) && !off.votesGone && m.path);
    }
    for (uint32_t keep = 0; keep < 8; ++keep) {                 // the lab: exactly what is named stays
        Machine m;
        m.kept = keep;
        LinkOff<Machine> off(m);
        CHECK(off.run(true, keep) && m.path == bool(keep & KeepPath) && m.chip == bool(keep & KeepChip) && m.reset);
        CHECK((m.words[Votes][kVotesA] & kVotesABits) == (keep & KeepMemoryClocks ? kMemoryClocks : 0));
    }
    printf("link off: %u checks, %u bad\n", checks, bad);
    return bad != 0;
}
