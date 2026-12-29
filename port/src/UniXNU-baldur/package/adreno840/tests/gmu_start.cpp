// SPDX-License-Identifier: BSD-2-Clause-Patent
// IcelandGmu.c: the management core's start on a model of its registers. The limits for register accesses stand before anything else is touched, at the first
// start and at every one after a rest, and one that is not taken does not keep the GPU from starting.
//   xcrun clang -c package/adreno840/IcelandGmu.c -o /tmp/g.o && xcrun clang++ -std=c++20 -Wall -Wextra package/adreno840/tests/gmu_start.cpp /tmp/g.o -o /tmp/gmu && /tmp/gmu
#include <cstdio>
#include <cstdlib>
#include <map>
#include <utility>
#include <vector>
#include "../IcelandGmu.h"
#define CHECK(ok) do { if (!(ok)) { std::printf("FAILED line %d: %s\n", __LINE__, #ok); std::exit(1); } } while (0)

struct Chip {
    std::map<std::pair<unsigned, uint32_t>, uint32_t> word;
    std::vector<std::pair<unsigned, uint32_t>> order;           // every access: the window, the place
    unsigned deaf = 0;                                          // ports that do not take a limit
    unsigned written = 0;
    void rest() { word.clear(), order.clear(), word[{IGM_WIN_GMU, IGM_GMU(IGM_CM3_SYSRESET)}] = 1; }
};
static bool isLimit(unsigned window, uint32_t at) { return window == IGM_WIN_CXMISC && at >= IGM_CX_AHB_CNTL(0) && at < IGM_CX_AHB_CNTL(IGM_AHB_PORTS); }
static int read32(void *c, unsigned window, uint32_t at, uint32_t *out)
{
    Chip &chip = *static_cast<Chip *>(c);
    chip.order.push_back({window, at});
    *out = chip.word[{window, at}];
    return 0;
}
static int write32(void *c, unsigned window, uint32_t at, uint32_t value)
{
    Chip &chip = *static_cast<Chip *>(c);
    chip.order.push_back({window, at});
    if (isLimit(window, at)) {
        ++chip.written;
        if (chip.deaf >> ((at - IGM_CX_AHB_CNTL(0)) / 4) & 1) return 0;
    }
    chip.word[{window, at}] = value;
    if (window == IGM_WIN_GMU && at == IGM_GMU(IGM_CM3_SYSRESET) && !value) chip.word[{window, IGM_GMU(IGM_CM3_FW_INIT_RESULT)}] = 0x100;
    if (window == IGM_WIN_GMU && at == IGM_GMU(IGM_HFI_CTRL_INIT)) chip.word[{window, IGM_GMU(IGM_HFI_CTRL_STATUS)}] = 1;
    return 0;
}
static int hfi(void *, volatile uint32_t *, uint32_t, uint32_t) { return 0; }

int main()
{
    // KGSL's own numbers: 150 MHz and 3410 us are 2^18 cycles, 1.75 ms; never as long as the bus's limit, never below 1 ms.
    CHECK(igm_access_limit(IGM_HUB_MHZ, IGM_BUS_LIMIT_US) == 0x1b11);
    CHECK(igm_access_limit(200, 3410) == 0x1b12 && igm_access_limit(150, 6800) == 0x1b12);
    CHECK(!igm_access_limit(150, 1000) && !igm_access_limit(0, 3410) && !igm_access_limit(150, 0) && !igm_access_limit(~0u, ~0u));
    for (uint32_t mhz = 100; mhz <= 700; ++mhz)
        for (uint32_t us = 1; us < 20000; us += 7)
            if (const uint32_t v = igm_access_limit(mhz, us)) {
                const uint64_t cycles = 2ull << (v & 31);
                CHECK((v & ~31u) == 0x1b00 && cycles < uint64_t(mhz) * us && cycles >= 1000ull * mhz && 2 * cycles >= uint64_t(mhz) * us);
            }

    const std::vector<uint32_t> file = {0x0, 8, 0, 0, 0x11, 0x22, 0x10004ff8 - 0xff8, 4, 0, 0, 0x33};
    std::vector<uint32_t> icache(0xffc000 / 4), dummy(0x1000), log(0x1000), queue(0x1000);
    const auto memory = [](std::vector<uint32_t> &v, uint32_t iova) { return igm_memory{v.data(), uint32_t(v.size() * 4), iova}; };
    igm_config config = {reinterpret_cast<const uint8_t *>(file.data()), file.size() * 4, memory(icache, 0x4000), memory(dummy, 0x60000000), {}, memory(log, 0x60010000),
                         memory(queue, 0x60020000), hfi, nullptr, 0, 0};
    Chip chip;
    const igm_io io = {&chip, read32, write32, nullptr, nullptr};
    igm_result result;
    const auto start = [&] {
        chip.rest();
        chip.word[{IGM_WIN_GMU, IGM_GMU(IGM_CM3_DTCM_START + 0xff8)}] = 0x50030021;
        return igm_cold_start(&io, &config, &result);
    };
    CHECK(start() == IGM_OK && result.phase == 8 && !result.limits && !chip.written);           // not asked for: not touched, not even read
    for (const auto &[window, at] : chip.order) CHECK(!isLimit(window, at));

    config.access_limit = igm_access_limit(IGM_HUB_MHZ, IGM_BUS_LIMIT_US);
    for (int i = 0; i < 3; ++i) {                                                               // the first start and two after a rest, which forgets them
        chip.written = 0;
        CHECK(start() == IGM_OK && result.limits == 0x1f && chip.written == IGM_AHB_PORTS);
        for (size_t n = 0; n < 2 * IGM_AHB_PORTS; ++n) CHECK(isLimit(chip.order[n].first, chip.order[n].second));
        for (size_t n = 2 * IGM_AHB_PORTS; n < chip.order.size(); ++n) CHECK(!isLimit(chip.order[n].first, chip.order[n].second));
    }
    chip.deaf = 1u << 3;
    CHECK(start() == IGM_OK && result.phase == 8 && result.limits == 0x17);                     // told, and no more
    // The battery's current limit: its counters stand before the GMU runs, and the one for the busy time keeps its choice.
    const std::pair<unsigned, uint32_t> counters = {IGM_WIN_GMU, IGM_GMU(IGM_POWER_COUNTER_SELECT_XO0)};
    chip.deaf = 0;
    CHECK(start() == IGM_OK);
    for (const auto &at : chip.order) CHECK(at != counters);                                    // not asked for
    config.throttles = 1;
    chip.rest(), chip.word[counters] = 0x11223320, chip.word[{IGM_WIN_GMU, IGM_GMU(IGM_CM3_DTCM_START + 0xff8)}] = 0x50030021;
    CHECK(igm_cold_start(&io, &config, &result) == IGM_OK && chip.word[counters] == 0x19171320);
    size_t set = 0, runs = 0;
    for (size_t n = 0; n < chip.order.size(); ++n) {
        if (chip.order[n] == counters) set = n;
        if (chip.order[n] == std::pair<unsigned, uint32_t>{IGM_WIN_GMU, IGM_GMU(IGM_CM3_SYSRESET)}) runs = n;
    }
    CHECK(set && set < runs);
    std::puts("gmu start: ok");
}
