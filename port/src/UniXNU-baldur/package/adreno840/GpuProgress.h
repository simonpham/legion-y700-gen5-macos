// SPDX-License-Identifier: BSD-2-Clause-Patent
// Does anything run in the graphics chip? Its status word says "busy" for a long shader and for a chip that hangs. Its performance counters tell them apart:
// a chip that works runs instructions, reads its cache, covers tiles or copies pixels. The hang rule asks them (BaldurGpuHang.h, BGH_MODE_STILL).
//
// Which counters exist, their registers and how a processor reads them while the chip works: Qualcomm's KGSL (adreno_gen8_perfcounter.c, gen8_reg.h, GPL-2.0:
// facts only) and Mesa (a6xx.xml, a8xx_perfcntrs.xml/json, MIT) agree on every number below. For the chips before the A6xx KGSL looked for hangs the same
// way: arithmetic cycles, instruction fetches, branches of pixel programs and triangles, every 200 ms (a5xx_ft_perf_counters, fault_detect_read_compare).
// Linux's msm driver does not count: it compares where the command processor stands and, on chips whose core rests between pictures, leaves the rest to
// the chip's own hang detector (a6xx_progress, a6xx_fault_detect_irq).
//
// No "busy cycles" here and no "cycles an execution unit works": they could run in a chip that hangs. A counter that does run in one makes the rule no worse
// than it was, it only never comes early. The registers that choose are in the list of those that no program's command list may write
// (IcelandA840Protect), so nobody makes them count something else; that list is for the command processor, the driver's own loads and stores pass.
//
// While a job runs, or hangs, only what KGSL touches for a reading is touched: the block that has the status word too (RBBM). The registers that choose are
// in the units themselves, and nobody knows whether a unit that hangs answers a load. They are read back once, when the core starts. Whether the counters
// still count after that is seen from the jobs that finish (bgh_state::counts_run).
#pragma once
#include <stddef.h>
#include <stdint.h>
#include "BaldurGpuHang.h"

namespace baldur_gpu_progress {

struct Counter {
    const char *name;
    uint8_t pipe;                                               // CP_APERTURE_CNTL_HOST for the register that chooses: 0 any, 1 the pipe that draws (BR)
    uint16_t choose, what;                                      // that register, and the event to count
    uint16_t at;                                                // the counter, low word; the high one is behind it
};
constexpr uint8_t kAny = 0, kDraws = 1;
constexpr Counter kCounters[] = {
    {"vertex", kAny, 0xae80, 43, 0x26e},                        // SP 0: VS_INSTRUCTIONS
    {"pixel", kAny, 0xae81, 44, 0x270},                         // SP 1: FS_INSTRUCTIONS
    {"compute", kAny, 0xae82, 56, 0x272},                       // SP 2: CS_INSTRUCTIONS
    {"arithmetic", kAny, 0xae83, 2, 0x274},                     // SP 3: ALU_WORKING_CYCLES, of every stage (SP_PERFCTR_SHADER_MASK)
    {"sorting", kAny, 0xae98, 2, 0x2fc},                        // SP 24: the same for the pipe that sorts triangles into tiles (BV), which has counters of its own
    {"cache", kAny, 0xe20, 52, 0x226},                          // UCHE 0: RAM_READ_REQ, the second level cache is read, by whomever
    {"tiles", kDraws, 0x8720, 5, 0x21e},                        // RAS 0: SUPER_TILES, triangles that are filled, with a shader or without
    {"copies", kDraws, 0x8e10, 26, 0x29e},                      // RB 0: 2D_VALID_PIXELS, copies and fills
};
constexpr unsigned kCount = sizeof kCounters / sizeof kCounters[0];
static_assert(kCount == BGH_COUNTERS, "the rule keeps as many numbers as there are counters");

constexpr uint16_t kOn = 0x460, kOnSlices = 0x500;              // RBBM_PERFCTR_CNTL, RBBM_SLICE_PERFCTR_CNTL
constexpr uint16_t kFlush = 0x44c, kFlushSlices = 0x5eb, kFlushed = 0x1a1;      // ..._FLUSH_HOST_CMD, ..._FLUSH_HOST_STATUS
constexpr unsigned kPolls = 10, kPollUs = 10;                   // as KGSL waits

// Port: rd(register), wr(register, value); aperture(pipe); powered(): the core has power, so its registers may be touched; order(): all writes are out; us(n) waits.

// With every start and restart of the core, before it gets work. After a rest of the core its microcode does it (powerFillPwrup). False: it did not take them.
template <class P> bool choose(P &p)
{
    p.wr(kOn, 1), p.wr(kOnSlices, 1);
    bool taken = p.rd(kOn) == 1 && p.rd(kOnSlices) == 1;
    for (const Counter &c : kCounters) p.aperture(c.pipe), p.wr(c.choose, c.what), taken = p.rd(c.choose) == c.what && taken;
    p.aperture(kAny);
    return taken;
}

// In a thread that keeps the core powered. 27 loads at most, and 100 us when the chip does not answer.
template <class P> void read(P &p, bool chosen, bgh_counts &out)
{
    out = {};
    if (!chosen) { out.unread = "the chip did not take what they should count"; return; }
    if (!p.powered()) { out.unread = "the core has no power"; return; }
    // The units keep the newest part themselves until they are told to hand it over.
    p.wr(kFlush, 1), p.wr(kFlushSlices, 1), p.order();
    for (unsigned n = 0; !(p.rd(kFlushed) & 1); ++n) {
        if (n == kPolls) { out.unread = "the chip did not hand them over"; return; }
        p.us(kPollUs);
    }
    for (unsigned i = 0; i < kCount; ++i) {
        const uint32_t low = p.rd(kCounters[i].at);
        out.at[i] = uint64_t(p.rd(uint16_t(kCounters[i].at + 1))) << 32 | low;
    }
}

// For the log, behind what is known of a job: what its counters did while it was looked at. `print` is snprintf.
template <class Print> int tell(const bgh_state &s, char *text, int room, Print print)
{
    int n = 0;
    const auto add = [&](auto... words) { if (n < room) n += print(text + n, size_t(room - n), words...); };
    if (room > 0) text[0] = 0;
    if (!s.compared) add("its counters say nothing (%s)", s.counts.unread ? s.counts.unread : "too few looks");
    else if (!s.ran) add("its counters stood still in all of %u looks%s", s.compared, s.counts_run ? "" : ", as they did for jobs that finished");
    else {
        add("its counters ran in %u of %u looks:", s.ran, s.compared);
        for (unsigned i = 0; i < kCount; ++i) if (s.grown[i]) add(" %s %llu", kCounters[i].name, (unsigned long long)s.grown[i]);
    }
    if (s.still_rule_us) add("; rule 3 says hung after %u ms", unsigned(s.still_rule_us / 1000));
    add("; the chip's own detector %s", !s.counts.rang ? "is silent" : s.rang_before ? "said hung before the first look" : "says hung");
    return n;
}

}  // namespace baldur_gpu_progress
