// SPDX-License-Identifier: BSD-2-Clause-Patent
// GpuKept.h against a model of the graphics block's address unit: nothing is read while its domain or its clock is off, what was lost comes back in an order
// in which no stream ever reaches an open bank with foreign tables, and what cannot come back is said.
#include "../GpuKept.h"
#include <cstdio>
#include <cstdlib>
#include <map>
#include <vector>
using namespace baldur_gpu_kept;
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)

struct Chip {
    std::map<uint32_t, uint32_t> r;
    bool domain = true, clock = true, wakes = true, deaf = false, stuck = false;
    unsigned writes = 0, woken = 0, waited = 0;
    static constexpr uint32_t kPage = 0x1000, kFirst = 0x10000;     // ID1: 4 KiB pages, 2^(3+1) of them before the banks
    Chip() { reset(); }
    void reset()                                                    // as after the supply came back
    {
        r.clear();
        r[kId0] = 24, r[kId1] = 3u << 28;
        r[kGlobal] = 0x00200001, r[kSacr] = 0;
        for (unsigned n = 0; n < 24; ++n) r[kS2cr + 4 * n] = 0x10000;  // untranslated
    }
    void set()                                                      // as the driver leaves it
    {
        r[kGlobal] = 0x00200000, r[kSacr] = 0x04000000;
        const uint32_t stream[3] = {0, 1, 5}, bank[3] = {0, 0, 1};
        for (unsigned n = 0; n < 24; ++n) r[kS2cr + 4 * n] = 0x20000;
        for (unsigned n = 0; n < 3; ++n) r[kSmr + 4 * n] = 1u << 31 | stream[n], r[kS2cr + 4 * n] = bank[n];
        for (unsigned b = 0; b < 2; ++b) {
            r[kPage + kCbar + 4 * b] = 0x1f300 + b, r[kPage + kCba2r + 4 * b] = 1;
            for (uint32_t at : kBank) r[kFirst + b * kPage + at] = 0xa0000000u + b * 0x1000 + at;
            r[kFirst + b * kPage + kSctlr] = 0x1467;
        }
    }
    void there() const { if (!domain || !clock) std::printf("a read without power\n"), std::exit(1); }
    uint32_t cc(uint32_t at) const { return at == kDomainState ? domain ? kIsOn : 0 : at == kUnitClock ? clock ? 1 : kStands : 0; }
    uint32_t rd(uint32_t at) { there(); if (at == kTlbStatus) return stuck; return r.count(at) ? r[at] : 0; }
    void wr(uint32_t at, uint32_t value)
    {
        there(), ++writes;
        if (at == kTlbAll) emptied = true;
        if (at >= kFirst && !(at & 0xfff) && (value & 1)) {         // a bank opens: its settings are all there and the cache is empty
            CHECK(emptied);
            for (uint32_t s : kBank) CHECK(r[at + s] == 0xa0000000u + (at - kFirst) + s);
            CHECK(r[kPage + kCba2r + 4 * ((at - kFirst) / kPage)] == 1);
        }
        if (at >= kSmr && at < kSmr + 4 * 24 && value >> 31) CHECK(r[kS2cr + (at - kSmr)] < 2);    // a stream counts: it already leads to its bank
        if (at >= kFirst && (at & 0xfff)) CHECK(!(r[at & ~0xfffu] & 1));                            // no bank changes while it is open
        if (!deaf || at < kFirst) r[at] = value;
    }
    uint64_t counter = 5000000, own = 123;                          // the block's clock runs on its own
    uint64_t now() { counter += 3, own += 3; return counter; }
    uint64_t time() { there(); counter += 3, own += 3; return own; }
    void time(uint64_t value) { there(), own = value; }
    void us(unsigned) { ++waited; }
    bool wake() { ++woken; if (wakes) domain = clock = true; return wakes; }
    bool emptied = false;
};

int main()
{
    Chip c;
    c.set();
    const auto before = c.r;
    Kept k;
    CHECK(!keep(c, k) && k.known && k.streams == 24 && k.banks == Chip::kFirst);
    // Nothing lost: nothing written.
    Back b = back(c, k);
    CHECK(!b.wrong && !b.lost && !b.domain && !b.clock && !c.writes);
    // The unit forgot everything, its domain stayed on.
    c.reset(), b = back(c, k);
    CHECK(!b.wrong && b.lost > 30 && !b.domain && !c.woken);
    for (const auto &[at, value] : before) CHECK(c.r[at] == value);
    // The domain went as well.
    c.reset(), c.domain = c.clock = false, c.emptied = false, c.counter += 19200000, c.own = 0, b = back(c, k);     // a second later, and its clock began anew
    CHECK(!b.wrong && b.domain && b.lost && c.woken == 1 && b.clock);
    CHECK(c.own - (c.counter + k.ahead) + 100 < 200);
    for (const auto &[at, value] : before) CHECK(c.r[at] == value);
    // One setting only.
    c.writes = 0, c.emptied = false, c.r[Chip::kFirst + 0x20] ^= 0x1000, b = back(c, k);
    CHECK(!b.wrong && b.lost == 1 && c.r[Chip::kFirst + 0x20] == before.at(Chip::kFirst + 0x20));
    // What cannot come back is said.
    c.reset(), c.deaf = true, b = back(c, k); CHECK(b.wrong && !(c.r[Chip::kFirst] & 1)); c.deaf = false;
    c.reset(), c.stuck = true, b = back(c, k); CHECK(b.wrong && c.waited == 1000); c.stuck = false;
    c.reset(), c.domain = false, c.wakes = false, b = back(c, k); CHECK(b.wrong && b.domain); c.wakes = true;
    CHECK(keep(c, k) && !k.known && back(c, k).wrong);          // off: not read at all, and nothing to bring back
    c.domain = true, c.reset();
    CHECK(keep(c, k) && !k.known);                                  // on, but nobody has opened the core's bank
    std::printf("the graphics block's address unit: good\n");
}
