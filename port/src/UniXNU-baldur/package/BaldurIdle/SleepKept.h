// SPDX-License-Identifier: BSD-2-Clause-Patent
// What the chip still knows after a sleep without its main supply. Before it, the last core notes the settings that nobody writes again by himself: the serial
// engines of the touch panel, Bluetooth, the amplifiers, the motor and the backlight, their clocks, the graphics block's clocks and its address unit. After it,
// the same core compares. Reads only, and only what answers: a register whose clock stands, or whose domain is off, would stop the machine.
// For the lab (baldur-sleep-lab=1): the list of what a driver has to bring back itself.
#pragma once
#include <stdint.h>

namespace baldur_kept {

// The clock controller at 0x100000 (Linux gcc-kaanapali.c): a branch runs while bit 31 is clear. The graphics block's own at 0x3d90000 (IcelandGpuBoard.h).
constexpr uint64_t kGcc = 0x100000, kGpuCc = 0x3d90000;
constexpr uint32_t kGccBytes = 0xa9000 + 0x1000, kGpuCcBytes = 0x9800, kStands = 1u << 31, kDomainOn = 1u << 31;
constexpr uint32_t kGpuAhb = 0x71004, kGpuDomain = 0x9080, kGpuSmmuClock = 0x90d4;      // the way to the block's registers, its CX domain, the GMU's clock

// GeniSerial.h's names: what a driver sets once. Not the FIFOs (reading one takes a byte away) and not the states.
constexpr uint16_t kEngine[] = {0x24, 0x28, 0x48, 0x4c, 0x64, 0x68, 0x7c, 0x22c, 0x254, 0x258, 0x25c, 0x260, 0x264, 0x268, 0x26c, 0x270, 0x280, 0x284, 0x288, 0x28c,
                                0x294, 0x2a4, 0x2a8, 0x614, 0x644, 0x80c, 0x810, 0x814, 0xe18, 0xe1c, 0xe30};
// The engine's branch, and its root's settings: source and divider, M, N, D (cmd_rcgr is 0x10 behind the branch).
constexpr uint16_t kClock[] = {0x00, 0x14, 0x18, 0x1c, 0x20};
constexpr uint16_t kGpuClocks[] = {0x7000, 0x9004, 0x9008, 0x9080, 0x9094, 0x90bc, 0x90d4, 0x90e4, 0x90e8, 0x90ec, 0x931c, 0x93e8, 0x93ec, 0x93f4};
// The address unit's switch, its first 16 streams and where they go. The banks' own settings hang on the same supply.
constexpr uint16_t kGpuSmmu[] = {0x000, 0x800, 0x804, 0x808, 0x80c, 0x810, 0x814, 0x818, 0x81c, 0x820, 0x824, 0x828, 0x82c, 0x830, 0x834, 0x838, 0x83c,
                                 0xc00, 0xc04, 0xc08, 0xc0c, 0xc10, 0xc14, 0xc18, 0xc1c, 0xc20, 0xc24, 0xc28, 0xc2c, 0xc30, 0xc34, 0xc38, 0xc3c};

enum class Needs : uint8_t {Nothing, Clocks, Graphics, GraphicsDomain};
struct Place {
    const char *name;
    uint64_t at;
    uint32_t bytes;
    const uint16_t *list;
    uint8_t count;
    Needs needs;
    uint32_t clocks[4];                                         // these branches have to run
};
#define BALDUR_KEPT(LIST) LIST, uint8_t(sizeof LIST / sizeof LIST[0])
constexpr Place kPlaces[] = {
    {"the touch panel's engine", 0x1a80000, 0x1000, BALDUR_KEPT(kEngine), Needs::Clocks, {0x23564, 0x23550, 0x2354c, 0xa9004}},
    {"Bluetooth's engine", 0x1994000, 0x1000, BALDUR_KEPT(kEngine), Needs::Clocks, {0x2340c, 0x233f8, 0x233f4, 0xa8630}},
    {"the amplifiers' engine", 0xa90000, 0x1000, BALDUR_KEPT(kEngine), Needs::Clocks, {0x2315c, 0x23148, 0x23144, 0x183cc}},
    {"the motor's engine", 0xa98000, 0x1000, BALDUR_KEPT(kEngine), Needs::Clocks, {0x2315c, 0x23148, 0x23144, 0x18644}},
    {"the backlight's engine", 0x890000, 0x1000, BALDUR_KEPT(kEngine), Needs::Clocks, {0x232b4, 0x232a0, 0x2329c, 0x1e4f4}},
    {"the touch panel's clock", kGcc + 0xa9004, 0x100, BALDUR_KEPT(kClock), Needs::Nothing, {}},
    {"Bluetooth's clock", kGcc + 0xa8630, 0x100, BALDUR_KEPT(kClock), Needs::Nothing, {}},
    {"the amplifiers' clock", kGcc + 0x183cc, 0x100, BALDUR_KEPT(kClock), Needs::Nothing, {}},
    {"the motor's clock", kGcc + 0x18644, 0x100, BALDUR_KEPT(kClock), Needs::Nothing, {}},
    {"the backlight's clock", kGcc + 0x1e4f4, 0x100, BALDUR_KEPT(kClock), Needs::Nothing, {}},
    {"the graphics block's clocks", kGpuCc, kGpuCcBytes, BALDUR_KEPT(kGpuClocks), Needs::Graphics, {}},
    {"the graphics block's address unit", 0x3da0000, 0x1000, BALDUR_KEPT(kGpuSmmu), Needs::GraphicsDomain, {}},
};
#undef BALDUR_KEPT
constexpr unsigned kCount = sizeof kPlaces / sizeof kPlaces[0], kMost = 40;

struct Seen { bool read; uint32_t value[kMost]; };
struct Found { bool compared, wasRead; uint8_t lost, count; uint16_t first; uint32_t before, after; };

// Chip: gcc(offset), gpuCc(offset), rd(place, offset).
template <typename Chip> bool answers(const Chip &chip, const Place &p)
{
    if (p.needs == Needs::Nothing) return true;
    if (p.needs == Needs::Clocks) {
        for (const uint32_t clock : p.clocks) if (chip.gcc(clock) & kStands) return false;
        return true;
    }
    if (chip.gcc(kGpuAhb) & kStands) return false;
    return p.needs == Needs::Graphics || ((chip.gpuCc(kGpuDomain) & kDomainOn) && !(chip.gpuCc(kGpuSmmuClock) & kStands));
}
// Bit 31 of a branch, and of a domain, is its state, not a setting: a clock that stands or runs in between is no loss.
constexpr uint32_t setting(const Place &p, uint32_t value) { return p.needs == Needs::Nothing || p.needs == Needs::Graphics ? value & ~kStands : value; }

template <typename Chip> void note(const Chip &chip, Seen (&seen)[kCount])
{
    for (unsigned n = 0; n < kCount; ++n) {
        const Place &p = kPlaces[n];
        seen[n].read = answers(chip, p);
        for (unsigned i = 0; seen[n].read && i < p.count; ++i) seen[n].value[i] = setting(p, chip.rd(n, p.list[i]));
    }
}
template <typename Chip> Found compare(const Chip &chip, const Seen (&seen)[kCount], unsigned n)
{
    const Place &p = kPlaces[n];
    Found found = {};
    found.count = p.count;
    found.wasRead = seen[n].read;
    if (!found.wasRead || !answers(chip, p)) return found;
    found.compared = true;
    for (unsigned i = 0; i < p.count; ++i) {
        const uint32_t now = setting(p, chip.rd(n, p.list[i]));
        if (now == seen[n].value[i]) continue;
        if (!found.lost++) found.first = p.list[i], found.before = seen[n].value[i], found.after = now;
    }
    return found;
}

}  // namespace baldur_kept
