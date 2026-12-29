// SPDX-License-Identifier: BSD-2-Clause-Patent
// The power chips' own meter: PMK8850 adds up the power of up to 23 of its and its neighbours' regulators in shared registers (peripherals a0: which
// ones and how, a2: the sums). Nothing here touches hardware (tests/power_meter.cpp). The layout is that of Qualcomm's qti_power_telemetry.c for SM8850.
#pragma once
#include <stdint.h>

namespace baldur_meter {

constexpr uint32_t kFirst = 0x45, kConfigBytes = 8 + 3 * 23, kDataBytes = 8 + 5 * 23, kChannels = 23, kTrigger = 0xe5;
constexpr uint32_t kSwitch = kFirst;                            // of the sums' registers: 80 while the meter runs

struct Setup {
    uint32_t period_ms;                                         // between two samples that are added
    uint32_t unit_uw;                                           // microwatts for each count
    struct {uint16_t regulator; bool on;} channel[kChannels];   // power chip's address << 8 | peripheral
};

inline Setup setup(const uint8_t (&c)[kConfigBytes])
{
    Setup s = {};
    const uint32_t timer = uint32_t(c[5]) << 8 | c[4];
    s.period_ms = uint32_t(uint64_t(timer) * (1u << (c[7] & 15)) * 1000 / (c[6] & 8 ? 10 : 32000));
    s.unit_uw = c[3] ? 6400 : 400u << (c[6] & 7);
    for (uint32_t i = 0; i < kChannels; ++i) {
        const uint8_t *e = c + 8 + 3 * i;
        s.channel[i].on = (e[0] & 0x80) && (e[2] & 8);
        s.channel[i].regulator = uint16_t((e[0] & 31) << 8 | e[1]);
    }
    return s;
}
// The chip's supply that a regulator feeds (hwinfo/live.dts: "cx.lvl" is pmh0110_g_s5_level and so on; a chip's Sn is its peripheral 9b + 3 (n - 1)).
inline const char *supply(uint16_t regulator)
{
    constexpr struct {uint16_t regulator; const char *name;} kSupplies[] = {{0x6a7, "cx"}, {0x8b6, "mx"}, {0x3ad, "mmcx"}, {0x5b3, "mxc"}, {0x59b, "gfx"},
        {0x5b6, "gmxc"}, {0x6b0, "lcx"}, {0x89b, "ebi"}, {0x39b, "mss"}, {0x39e, "nsp"}, {0x3a4, "nsp2"}};
    for (const auto &s : kSupplies) if (s.regulator == regulator) return s.name;
    return nullptr;
}
inline uint64_t sum(const uint8_t (&d)[kDataBytes], uint32_t channel)
{
    uint64_t value = 0;
    for (uint32_t i = 5; i--;) value = value << 8 | d[8 + 5 * channel + i];
    return value;
}
// Mean power in microwatts between two looks that are MS apart. The sums start at 0 again now and then (40 bits, or emptied): then it is not known, -1.
inline int64_t mean(uint64_t before, uint64_t after, const Setup &s, uint64_t ms)
{
    const uint64_t samples = s.period_ms ? ms / s.period_ms : 0;
    return after < before || !samples ? -1 : int64_t((after - before) * s.unit_uw / samples);
}

}  // namespace baldur_meter
