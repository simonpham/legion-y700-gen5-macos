// SPDX-License-Identifier: BSD-2-Clause-Patent
// The tables of requests the GMU gets at its start (IcelandHfi.c): supplies and memory.
#include "../IcelandHfi.h"
#include <cassert>
#include <cstdio>
#include <cstring>
#include <vector>

namespace {
struct Levels {
    std::vector<uint8_t> bytes;
    explicit Levels(std::vector<uint16_t> levels) { for (const uint16_t l : levels) bytes.push_back(uint8_t(l)), bytes.push_back(uint8_t(l >> 8)); }
    icd_resource resource(uint32_t address) const { return {address, bytes.data(), uint32_t(bytes.size())}; }
    uint16_t at(unsigned i) const { return uint16_t(bytes[2 * i] | bytes[2 * i + 1] << 8); }
    unsigned count() const { return unsigned(bytes.size() / 2); }
};
}

int main()
{
    // The first supply has no 0x33 and no 0x34: whoever asks for them gets 0x36. The second one has them all, up to 0x180.
    const Levels gfx({0, 0x32, 0x36, 0x38, 0x3c, 0x40, 0x4c, 0x50, 0x80, 0x90, 0xc0, 0xe0, 0x100, 0x180, 0x1a0, 0x1c0});
    const Levels second({0, 0x32, 0x33, 0x34, 0x36, 0x38, 0x40, 0x80, 0xc0, 0x100, 0x140, 0x180});
    const Levels mx({0, 0x40, 0x80, 0xc0, 0x100, 0x140, 0x180, 0x1c0}), cx({0, 0x30, 0x38, 0x40, 0x80, 0xc0, 0x100});
    const uint8_t bus[8] = {0x00, 0x09, 0x3d, 0x00, 0x04, 0x00, 0x00, 0x00};                     // a unit of 4000000, 4 wide
    icd_result db = {};
    db.found = (1u << ICD_RESOURCES) - 1;
    db.r[ICD_GFX] = gfx.resource(0x30010), db.r[ICD_GMXC] = second.resource(0x30020), db.r[ICD_MX] = mx.resource(0x30030), db.r[ICD_CX] = cx.resource(0x30040);
    for (const unsigned b : {ICD_SH0, ICD_MC0, ICD_ACV, ICD_CN0}) db.r[b] = {0x50000u + 4 * b, bus, 8};
    static ihf_tables t;
    assert(ihf_build(&db, &t) == IHF_OK);

    unsigned raised = 0;
    for (unsigned i = 0; i < IHF_GPU_LEVELS; ++i) {
        const unsigned p = t.gx[i] & 0xff, s = t.gx[i] >> 8 & 0xff;
        assert(p < gfx.count() && s < second.count() && gfx.at(p) >= ihf_gpu_levels[i].level && t.gx[i] >> 16 == gfx.at(p));
        assert(second.at(s) >= gfx.at(p) || s == second.count() - 1);                            // the second one never below the first
        raised += gfx.at(p) != ihf_gpu_levels[i].level;
    }
    assert(raised >= 2);

    unsigned with = 0, without = 0;
    for (unsigned i = 0; i < IHF_BWS; ++i) {
        const uint32_t mode = t.ib[i][2];
        assert(!!(mode >> 29 & 1) == !!ihf_bw_kbps[i]);                                          // a request, or none at all
        assert((mode & 0x3fff) == (ihf_bw_kbps[i] >= 10687500 ? 4u : 0u));
        ihf_bw_kbps[i] >= 10687500 ? ++with : ++without;
        for (unsigned b = 0; b < 2; ++b) assert(!!(t.ib[i][b] & 0x3fff) == !!ihf_bw_kbps[i]);     // the memory itself is asked for as before
    }
    assert(with == 6 && without == 6);

    // The clock's protection: one value for each speed from 282 MHz on, slowest first, and the bit of its place among the speeds. With fewer speeds, fewer values.
    for (const unsigned levels : {unsigned(IHF_GPU_LEVELS), 16u, 4u, 1u}) {
        uint32_t acd[IHF_ACD_WORDS];
        std::memset(acd, 0xa5, sizeof acd);
        ihf_acd(levels, acd);
        assert(acd[0] == 1 && acd[2] == 1);
        unsigned n = 0;
        for (unsigned i = 0; i < 32; ++i) {
            const bool there = i < levels && ihf_gpu_levels[i].khz >= 282000;
            assert((acd[1] >> i & 1) == there);
            if (there) assert(acd[4 + n++] == ihf_acd_levels[i] && (ihf_acd_levels[i] & 0xffff) == 0x5ffd);
        }
        assert(acd[3] == n && n == (levels < 5 ? 0 : levels - 4));
        for (unsigned i = 4 + n; i < IHF_ACD_WORDS; ++i) assert(!acd[i]);                       // nothing left over from before
    }
    // The current limits: the maker's words, and the table says its own size.
    assert(ihf_clx[0] == 0x20001 && ihf_clx[1] == 0x317c0000 && ihf_clx[6] == 100 && ihf_clx[7] == 0x307c0000 && ihf_clx[12] == 50);
    assert(ihf_limits[1] == IHF_TABLE_LIMITS && ihf_limits[2] * ihf_limits[3] + 4 == IHF_LIMITS_WORDS && IHF_BCL_DATA == 0x1f4ba7);
    assert(ihf_limits[4 + 24] == 0x101 && !ihf_limits[5 + 24] && ihf_limits[5 + 16] == 1);
    printf("requests of the GPU: the second supply reaches the first at %u speeds, %u of them raised; performance mode with %u of %u rates\n", IHF_GPU_LEVELS, raised, with, IHF_BWS);
}
