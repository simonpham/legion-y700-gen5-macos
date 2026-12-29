// SPDX-License-Identifier: BSD-2-Clause-Patent
// LogShelf.h on a storage in memory. log_shelf REGION_BIN COPY...: first the cases below, then the copies one after the other, one start each, into
// REGION_BIN, which tests/run.sh has tools/pull-earlier-logs.py read.
#include "../LogShelf.h"
#include <cstdio>
#include <cstdlib>
#include <vector>

static int bad;
#define CHECK(what) do { if (!(what)) { printf("line %d: %s\n", __LINE__, #what); bad = 1; } } while (0)

struct Medium {
    std::vector<uint8_t> held = std::vector<uint8_t>(size_t(kLogShelvesBlocks) * kLogShelfBlock, 0xa5);     // what an older system left there
    int writes = 0, until = 1 << 30;        // the power goes before write number `until`
    bool readable = true;
    bool inside(uint32_t block, uint32_t blocks) { const bool in = blocks && uint64_t(block) + blocks <= kLogShelvesBlocks; CHECK(in); return in; }
    bool read(uint32_t block, uint32_t blocks, void *to)
    {
        if (!readable || !inside(block, blocks)) return false;
        memcpy(to, &held[size_t(block) * kLogShelfBlock], size_t(blocks) * kLogShelfBlock);
        return true;
    }
    bool write(uint32_t block, uint32_t blocks, const void *from)
    {
        if (++writes >= until || !inside(block, blocks)) return false;
        memcpy(&held[size_t(block) * kLogShelfBlock], from, size_t(blocks) * kLogShelfBlock);
        return true;
    }
    bool sync() { return writes < until; }
    LogShelfHead head(uint32_t shelf) { LogShelfHead h; memcpy(&h, &held[size_t(shelf) * kLogShelfBlocks * kLogShelfBlock], sizeof h); return h; }
    bool holds(uint32_t number, const std::vector<uint8_t> &log)
    {
        for (uint32_t i = 0; i < kLogShelves; ++i) {
            const LogShelfHead h = head(i);
            if (memcmp(h.magic, "BDOLD001", 8) || h.number != number) continue;
            return h.bytes == log.size() && !memcmp(&held[(size_t(i) * kLogShelfBlocks + 1) * kLogShelfBlock], log.data(), log.size());
        }
        return false;
    }
    uint32_t used() { uint32_t n = 0; for (uint32_t i = 0; i < kLogShelves; ++i) n += !memcmp(head(i).magic, "BDOLD001", 8); return n; }
};

static std::vector<uint8_t> run(uint32_t n, size_t bytes = 5312512)
{
    std::vector<uint8_t> log(bytes);
    for (size_t i = 0; i < bytes; ++i) log[i] = uint8_t(i * 31 + n * 97 + (i >> 12));
    return log;
}

int main(int argc, char **argv)
{
    alignas(8) static uint8_t scratch[kLogShelfBlock];
    {   // every start keeps the run before; the last four stay
        Medium m;
        for (uint32_t n = 1; n <= 9; ++n) {
            const auto log = run(n);
            CHECK(shelveLog(m, log.data(), uint32_t(log.size()), scratch) == n);
            for (uint32_t old = n > 3 ? n - 3 : 1; old <= n; ++old) CHECK(m.holds(old, run(old)));
            CHECK(m.used() == (n < 4 ? n : 4));
        }
    }
    for (int until = 1; until <= 3; ++until) {      // the power goes in the middle: the three newest are there, nothing half is
        Medium m;
        for (uint32_t n = 1; n <= 4; ++n) { const auto log = run(n); shelveLog(m, log.data(), uint32_t(log.size()), scratch); }
        m.until = m.writes + until;
        const auto log = run(5);
        CHECK(shelveLog(m, log.data(), uint32_t(log.size()), scratch) == 0);
        for (uint32_t old = 2; old <= 4; ++old) CHECK(m.holds(old, run(old)));
        CHECK(m.holds(1, run(1)) == (until == 1) && !m.holds(5, log));
        m.until = 1 << 30;                          // the start after that
        CHECK(shelveLog(m, log.data(), uint32_t(log.size()), scratch) == 5 && m.holds(5, log) && m.holds(4, run(4)));
    }
    {   // what does not fit or cannot be read is refused, and nothing is written
        Medium m;
        const auto most = run(1, size_t(kLogShelfBlocks - 1) * kLogShelfBlock), more = run(1, size_t(kLogShelfBlocks - 1) * kLogShelfBlock + 1);
        CHECK(!shelveLog(m, more.data(), uint32_t(more.size()), scratch) && !shelveLog(m, nullptr, 1, scratch) && !shelveLog(m, more.data(), 0, scratch));
        m.readable = false;
        CHECK(!shelveLog(m, most.data(), uint32_t(most.size()), scratch) && !m.writes);
        m.readable = true;
        CHECK(shelveLog(m, most.data(), uint32_t(most.size()), scratch) == 1 && m.holds(1, most));
    }
    if (argc > 2) {
        Medium m;
        for (int i = 2; i < argc; ++i) {
            FILE *f = fopen(argv[i], "rb");
            std::vector<uint8_t> log(8u << 20);
            log.resize(f ? fread(log.data(), 1, log.size(), f) : 0);
            if (f) fclose(f);
            CHECK(shelveLog(m, log.data(), uint32_t(log.size()), scratch) == uint32_t(i - 1));
        }
        FILE *f = fopen(argv[1], "wb");
        CHECK(f && !fseek(f, long(65536 - kLogShelvesBlocks) * kLogShelfBlock, SEEK_SET) && fwrite(m.held.data(), 1, m.held.size(), f) == m.held.size());
        if (f) fclose(f);
    }
    puts(bad ? "FAILED" : "all right");
    return bad;
}
