// SPDX-License-Identifier: BSD-2-Clause-Patent
// Who keeps the chip's main supply on? The always-on processor knows: every processor on the chip, and some blocks by themselves, ask it for a level. Asked over its
// mailbox (QcomAop.h) it writes the answer into its own memory:
//   kWho[...]    what each one asks for now: of the main supply (CX), a level's index, 0 for nothing; or of the memory, two numbers
//   kWatch[...]  it writes the same down by itself again and again, also while all our cores stand still, and keeps it until it is read
// The words and the places are those of the vendor's Linux (qcom_stats.c, sys_pm_vx.c, "qcom,sys-pm-canoe"). Reading changes nothing.
#pragma once
#include <stdarg.h>
#include <stdint.h>
#ifdef KERNEL
#include <libkern/libkern.h>
#else
#include <stdio.h>
#include <string.h>
#endif

namespace baldur_voters {

constexpr uint64_t kStats = 0x0c3f0000, kRecord = 0x0c320000;           // ram@c3f0000, sys-pm-vx@c320000, 0x400 bytes each
constexpr uint32_t kWords = 0x400 / 4;
constexpr const char *kAskCx = "{class: misc_debug, res: cx_vote}", *kAskMemory = "{class: ddr, res: drvs_ddr_votes}";
// A look a second, written out after five. cxpc: what keeps CX on; rbsc: what keeps the whole chip (its crystal) up.
constexpr const char *kWatchCx = "{class: lpm_mon, type: cxpc, dur: 1000, flush: 5, ts_adj: 1}", *kWatchChip = "{class: lpm_mon, type: rbsc, dur: 1000, flush: 5, ts_adj: 1}",
                     *kWatchOff = "{class: lpm_mon, type: cxpc, dur: 1000, flush: 1, log_once: 1}";
// Two steps of its deep sleep can be left out (read in this tablet's own aop_a, 1 January 2027): with cx_mol it asks itself for the main supply's lowest working level, so that it does not go off;
// with aoss_slp it does not sleep itself. They stand until they are taken back or the tablet restarts. ddr_mol is taken too, but there it only sets a flag that nothing reads.
struct Leave {const char *what, *text;};
constexpr Leave kLeave[] = {{"cx stays", "{class: cx_mol, res: cx, val: mol}"}, {"cx goes", "{class: cx_mol, res: cx, val: off}"},
    {"aop stays", "{class: aoss_slp, res: sleep, val: disable}"}, {"aop goes", "{class: aoss_slp, res: sleep, val: enable}"}};
inline const char *leave(const char *what)                               // nullptr: no such step
{
    for (const Leave &l : kLeave) if (!strncmp(what, l.what, strlen(l.what))) return l.text;
    return nullptr;
}

constexpr unsigned kVoters = 28, kInside = 14;
constexpr const char *kVoter[kVoters] = {"TZ", "L3", "WE", "HYP", "SECPROC", "AUDIO", "AUDIO-CESTA", "AOP", "DEBUG", "GPU", "DISPLAY", "DISPLAY-CESTA", "COMPUTE", "TME-HW",
    "TME-SW", "MDM-SW", "MDM-HW", "MDM-CESTA", "WLAN-RF", "WLAN-BB", "CAM0-CESTA", "CAM1", "CAM2", "PCIE-CESTA", "MM-CESTA", "SOCCP", "DDR-AUX", "ARC-CPRF"};       // WE: the cores
constexpr uint32_t kMagic = 0xa1157a75, kAbsent = 0xdeaddead, kInvalid = 0xffffdead;

class Text {
    char *to_; size_t size_, at_ = 0;
public:
    Text(char *to, size_t size) : to_(to), size_(size) { if (size) to[0] = 0; }
    __attribute__((format(printf, 2, 3))) void add(const char *format, ...)
    {
        if (at_ >= size_) return;
        va_list values;
        va_start(values, format);
        const int n = vsnprintf(to_ + at_, size_ - at_, format, values);
        va_end(values);
        if (n > 0) at_ += size_t(n);
    }
};

// Where in the statistics the answer lies: behind the table of the memory's clocks, whose length stands before it. 0: not there.
constexpr uint32_t kTable = 0xb8 / 4;
inline uint32_t answerAt(const uint32_t (&stats)[kWords])
{
    const uint32_t clocks = stats[kTable + 1], at = kTable + 2 + 4 * clocks;
    return stats[kTable] == kMagic && clocks <= 20 && at + kVoters <= kWords ? at : 0;
}
constexpr uint32_t kNoSuch = 0xf0;                                     // from here on it is no level: 254 for the modem, which this tablet has not
constexpr uint32_t byteOf(const uint32_t *words, unsigned n)
{
    const uint32_t level = words[n / 4] >> (8 * (n % 4)) & 0xff;
    return level < kNoSuch ? level : 0;
}

inline bool whoCx(const uint32_t (&stats)[kWords], Text &out)
{
    const uint32_t at = answerAt(stats);
    if (!at) return false;
    const uint32_t *const inside = stats + at + kVoters / 4;
    out.add("the main supply stands at %u; asked for by", inside[(kInside + 3) / 4] & 0xff);
    for (unsigned n = 0; n < kVoters; ++n) if (const uint32_t level = byteOf(stats + at, n)) out.add(" %s=%u", kVoter[n], level);
    for (unsigned n = 0; n < kInside; ++n) if (const uint32_t level = byteOf(inside, n)) out.add(" inside%u=%u", n, level);
    return true;
}
inline bool whoMemory(const uint32_t (&stats)[kWords], Text &out)
{
    const uint32_t at = answerAt(stats);
    if (!at) return false;
    out.add("the memory is asked for by");
    for (unsigned n = 0; n < kVoters; ++n) {
        const uint32_t word = stats[at + n];
        if (word && word != kAbsent && word != kInvalid) out.add(" %s=%u/%u", kVoter[n], word >> 14 & 0x3fff, word & 0x3fff);
    }
    return true;
}

// The record: its kind and length, its pace (looks in a row, milliseconds between two), then for each row a time and one byte for each voter: in how many of the row's
// looks it asked. Those that asked in EVERY look of EVERY row kept the supply on by themselves.
inline bool record(const uint32_t (&words)[kWords], Text &out)
{
    const uint32_t kind = words[0] & 0xff, most = words[0] >> 8 & 0xff;
    const bool chip = kind == 0xaa;
    if ((!chip && kind != 0xcc && kind != 0xdd) || !words[1]) return false;
    // Every kind has all 28 voters in a row. The vendor's sys_pm_vx.c names only 16 for the whole chip, and would lose the row: on the tablet the times of two rows
    // stand eight words apart there too, five seconds of the 19.2 MHz clock.
    constexpr unsigned voters = kVoters, stride = 1 + voters / 4;
    unsigned rows = 0;
    while (rows < most && 2 + (rows + 1) * stride <= kWords && words[2 + rows * stride]) ++rows;
    const unsigned each = words[1] >> 24 ? words[1] >> 24 : 1, looks = rows * each;
    out.add("%s, %u looks, one every %u ms:", chip ? "the whole chip" : kind == 0xcc ? "the main supply" : "the memory", looks, words[1] & 0xffff);
    for (unsigned pass = 0; pass < 2; ++pass) {
        out.add(pass ? "; now and then" : " always held by");
        for (unsigned n = 0; n < voters; ++n) {
            unsigned asked = 0;
            for (unsigned l = 0; l < rows; ++l) asked += byteOf(words + 3 + l * stride, n);
            if (!asked || (asked >= looks) == bool(pass)) continue;
            pass ? out.add(" %s (%u)", kVoter[n], asked) : out.add(" %s", kVoter[n]);
        }
    }
    return true;
}

}  // namespace baldur_voters
