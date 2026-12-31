// SPDX-License-Identifier: BSD-2-Clause-Patent
// GpuProgress.h against a model of the chip's counters: nothing is touched while the core has no power, no unit is asked while a job runs, a counter is only
// believed when the chip took what it should count and when the units have handed over the newest part, and the log says what is known.
#include "../GpuProgress.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
using namespace baldur_gpu_progress;
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)

struct Chip {
    std::map<uint32_t, uint32_t> r;                                 // the pipe in the bits above 16 for the registers that have one for each
    uint32_t deaf = 0;                                              // the register that does not take what is written
    std::map<uint32_t, uint64_t> held, given;                       // by event: what the units have counted, and what they handed over
    unsigned pipe = 0, touched = 0, waited = 0, answers = 3;        // the hand-over is done after so many looks; 0: never
    unsigned left = 0;
    bool power = true, works = false, ordered = true, asked[2] = {};
    static bool piped(uint32_t reg) { return reg >= 0x8000 && reg < 0xa000; }
    uint32_t key(uint32_t reg) const { return piped(reg) ? reg | pipe << 16 : reg; }
    void aperture(unsigned p) { CHECK(!works); ++touched, pipe = p; }
    bool powered() { return power; }
    void order() { ordered = true; }
    void us(unsigned n) { waited += n; }
    void wr(uint32_t reg, uint32_t value)
    {
        CHECK(power); ++touched, ordered = false;
        if (reg == kFlush) asked[0] = true;
        else if (reg == kFlushSlices) asked[1] = true;
        else {
            CHECK(!works);
            if (key(reg) != deaf) r[key(reg)] = value;
            return;
        }
        left = answers;
    }
    uint32_t rd(uint32_t reg)
    {
        CHECK(power); ++touched;
        if (reg == kFlushed) {
            CHECK(ordered && asked[0] && asked[1]);
            if (left && !--left) given = held;
            return answers && !left;
        }
        for (const Counter &c : kCounters) if (reg == c.at || reg == c.at + 1u) {
            const uint64_t n = given[r[piped(c.choose) ? c.choose | uint32_t(c.pipe) << 16 : c.choose]];
            return uint32_t(reg == c.at ? n : n >> 32);
        }
        CHECK(!works);
        return r.count(key(reg)) ? r[key(reg)] : 0;
    }
};
static std::string told(const bgh_state &s)
{
    char text[400];
    const int n = tell(s, text, sizeof text, std::snprintf);
    CHECK(n == int(std::strlen(text)) && n < 380);
    return text;
}
static bool has(const std::string &text, const char *part) { return text.find(part) != std::string::npos; }

int main()
{
    for (unsigned a = 0; a < kCount; ++a) for (unsigned b = 0; b < a; ++b)
        CHECK(kCounters[a].at != kCounters[b].at && (kCounters[a].choose != kCounters[b].choose || kCounters[a].pipe != kCounters[b].pipe));
    bgh_counts got;
    {
        Chip c;
        read(c, false, got);
        CHECK(got.unread && !std::strcmp(got.unread, "the chip did not take what they should count") && !c.touched);
        CHECK(choose(c) && !c.pipe && c.r.at(kOn) == 1 && c.r.at(kOnSlices) == 1);
        CHECK(c.r.at(0xae82) == 56 && c.r.at(0x8720 | 1 << 16) == 5 && !c.r.count(0x8720));
        c.works = true;                                                                 // from here on no unit is asked, only the block with the status
        c.held[56] = 0x1234567890ull, c.held[5] = 7;
        read(c, true, got);
        CHECK(!got.unread && got.at[2] == 0x1234567890ull && got.at[6] == 7 && !got.at[0] && c.waited == 2 * kPollUs);
        c.held[56] += 5;                                                                // still in the units: a reading fetches it
        read(c, true, got);
        CHECK(!got.unread && got.at[2] == 0x1234567895ull);
        c.answers = 0, c.waited = 0;
        read(c, true, got);
        CHECK(got.unread && !std::strcmp(got.unread, "the chip did not hand them over") && !got.at[2] && c.waited == kPolls * kPollUs);
        c.power = false, c.touched = 0;
        read(c, true, got);
        CHECK(got.unread && !std::strcmp(got.unread, "the core has no power") && !c.touched);
    }
    {   // Every register that is set, deaf once: the core has not taken them.
        Chip good;
        CHECK(choose(good) && good.r.size() == kCount + 2);
        for (const auto &one : good.r) {
            Chip c;
            c.deaf = one.first;
            CHECK(!choose(c) && !c.pipe);
        }
    }
    // What the log says of a job.
    bgh_state s = {};
    CHECK(has(told(s), "say nothing (too few looks)") && has(told(s), "detector is silent"));
    s.counts.unread = "the core has no power";
    CHECK(has(told(s), "say nothing (the core has no power)"));
    s.counts.unread = nullptr, s.compared = 20, s.counts_run = 1, s.still_rule_us = 2012000, s.counts.rang = 1;
    CHECK(told(s) == "its counters stood still in all of 20 looks; rule 3 says hung after 2012 ms; the chip's own detector says hung");
    s.counts_run = 0, s.still_rule_us = 0, s.rang_before = 1;
    CHECK(told(s) == "its counters stood still in all of 20 looks, as they did for jobs that finished; the chip's own detector said hung before the first look");
    s.ran = 19, s.grown[2] = 123, s.grown[5] = 4;
    CHECK(has(told(s), "its counters ran in 19 of 20 looks: compute 123 cache 4;"));
    for (uint64_t &n : s.grown) n = 12345678901234ull;                                  // a second of everything: it still fits
    s.still_rule_us = 9500000;
    CHECK(has(told(s), "copies 12345678901234; rule 3 says hung after 9500 ms;"));
    char small[20];
    CHECK(tell(s, small, sizeof small, std::snprintf) >= int(sizeof small) && std::strlen(small) == sizeof small - 1);
    std::puts("ok");
}
