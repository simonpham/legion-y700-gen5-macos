// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of SecureLog.h: the lines of a ring as Gunyah writes it (tz_log.c's hypdbg_t), new ones only, after a round, and nothing from a damaged head.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include "SecureLog.h"
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)
using namespace baldur_secure;

struct Memory {
    std::vector<uint8_t> b = std::vector<uint8_t>(0x1000, 0);
    uint32_t rd(uint32_t at) const { uint32_t v; CHECK(!(at & 3) && at + 4 <= b.size()); std::memcpy(&v, &b[at], 4); return v; }
    void put32(uint32_t at, uint32_t v) { std::memcpy(&b[at], &v, 4); }
    uint32_t ring = 0x98, offset = 0, wrap = 0;
    Memory() { put32(0, 0x12345678), put32(4, 8), put32(8, ring), put32(20, 3); }
    void write(const std::string &text)
    {
        for (char c : text) { b[ring + offset] = uint8_t(c); if (++offset == b.size() - ring) offset = 0, wrap = (wrap + 1) & 0xffff; }
        put32(12, wrap | offset << 16);
    }
};

static std::vector<std::string> lines(const Memory &m, uint64_t from, uint32_t most)
{
    Log<Memory> log(m);
    CHECK(log.open(0x1000));
    std::vector<std::string> r;
    CHECK(log.tell(from, most, [&](const char *line) { r.push_back(line); }) == r.size());
    return r;
}

int main()
{
    CHECK(kPlaceAt == 0xb30 && kBytesAt == 0xb34);
    CHECK(plausible(0x80042000, 0x1000) && !plausible(0, 0x1000) && !plausible(0x80042000, 0) && !plausible(0x80042004, 0x1000) && !plausible(0x7ffff000, 0x2000));
    CHECK(!plausible(0x80dff000, 0x2000) && !plausible(0x80042000, 0xffffffff) && !plausible(0xffffffff, 0xffffffff) && !plausible(0x80042000, 0x1002));

    Memory m;
    CHECK(lines(m, 0, 40).empty());
    m.write("0 1.9 cold boot\n\n1 2.1 second\r\n");
    CHECK((lines(m, 0, 40) == std::vector<std::string>{"0 1.9 cold boot", "1 2.1 second"}) && (lines(m, 0, 1) == std::vector<std::string>{"1 2.1 second"}));
    Log<Memory> log(m);
    CHECK(log.open(0x1000) && log.faults() == 3);
    const uint64_t seen = log.end();
    CHECK(lines(m, seen, 40).empty());
    m.write("2 9.0 a \x01 fault");                          // still without its end
    CHECK((lines(m, seen, 40) == std::vector<std::string>{"2 9.0 a . fault"}));

    // Many rounds: always the newest, each line whole, never one that has been overwritten in part at its start only by chance.
    for (int n = 0; n < 5000; ++n) {
        const uint64_t before = log.end();
        const std::string text = "0 " + std::to_string(n) + " smmu fault " + std::string(n % 90, 'x');
        m.write("\n" + text + "\n");
        CHECK((lines(m, before, 40) == std::vector<std::string>{text}));
        CHECK(lines(m, 0, 5).size() == (n < 3 ? size_t(n) + 3 : 5u) || n < 3);
        CHECK(lines(m, 0, 5).back() == text);
    }
    // A line longer than what is shown at once comes in pieces, nothing is lost.
    const uint64_t before = log.end();
    m.write(std::string(450, 'y') + "\n");
    const auto pieces = lines(m, before, 40);
    CHECK(pieces.size() == 3 && pieces[0].size() == 200 && pieces[2].size() == 50);

    // The counter of rounds starts over.
    m.wrap = 0xffff, m.write("");
    const uint64_t late = log.end();
    m.write(std::string(0x1000, '\n') + "after\n");
    CHECK(log.end() < late && lines(m, late, 40).back() == "after");

    for (uint32_t bad : {0u, 17u, 0xffffffffu}) { Memory x; x.put32(4, bad); CHECK(!Log<Memory>(x).open(0x1000)); }
    for (uint32_t bad : {0u, 20u, 0x99u, 0x1000u, 0xfffffffcu}) { Memory x; x.put32(8, bad); CHECK(!Log<Memory>(x).open(0x1000)); }
    { Memory x; x.put32(12, 0xffff0000u | 5); Log<Memory> l(x); CHECK(l.open(0x1000)); (void)l.tell(0, 40, [](const char *) {}); }     // an offset outside
    std::puts("secure_log: all good");
}
