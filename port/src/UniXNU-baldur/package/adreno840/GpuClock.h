// SPDX-License-Identifier: BSD-2-Clause-Patent
// How high the GPU's clock and the memory are kept while a finger or pictures in a row move the screen, and how soon more work raises them.
// Nothing here touches hardware (tests/gpu_clock.cpp). The voltage rises with the clock, so a clock that is not needed is heat.
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace baldur_gpu_clock {

struct Rule {
    uint32_t floorMHz;              // the clock kept while something moves
    uint32_t comfort;               // percent: a clock is looked for at which the GPU is this busy
    uint32_t sprint;                // percent: this busy, and the highest clock allowed is taken at once
    uint32_t steady;                // percent: this busy for 16 ms, and the same happens; 0: never
    bool fullMemory;                // the memory at the clock's highest speed whenever something moves, and not only when the GPU has work
    uint32_t crowded, relaxed;      // percent: this busy, and the memory gets the clock's highest speed too; until it is less busy than the second
};
// debug.baldur_gpu_floors: 0 as always, 1 lower, 2 hardly any (by the work alone)
constexpr Rule kRules[3] = {{902, 50, 60, 45, true, 30, 30}, {646, 60, 85, 0, false, 50, 40}, {342, 70, 90, 0, false, 60, 50}};
constexpr const Rule &rule(uint32_t floors) { return kRules[floors < 3 ? floors : 0]; }

constexpr bool sprints(const Rule &r, uint32_t busy, uint64_t steadyNs) { return busy >= r.sprint || (r.steady && steadyNs >= 16000000ull); }
// The clock in Hz at which the work of the last look would have kept the GPU r.comfort percent busy.
constexpr uint64_t need(const Rule &r, uint64_t busyNs, uint64_t ns, uint64_t hz) { return ns ? busyNs * (hz / 1000) / ns * 100 / r.comfort * 1000 : 0; }

// ---- how fast the memory should be: a level of ihf_bw_kbps, 0 to 11 ----

struct Row { uint32_t usual, most; };                           // of a clock: what the vendor asks for with it, and the most he allows (qcom,bus-freq, bus-max)
struct Need {
    uint32_t busy;                                              // percent, smoothed
    bool moving;                                                // a finger, or pictures in a row
    bool fast;                                                  // the clock is 902 MHz or more
    bool saving, hot;                                           // Low Power Mode; so hot that only the work counts
    bool full;                                                  // the last answer was the highest because of the work
    bool dark = false;                                          // neither the panel nor a monitor shows a picture, and debug.baldur_gpu_dark is on
};
struct Memory { uint32_t level; bool full; };
constexpr uint32_t kPanel = 3;                                  // 6.07 GB/s: the panel alone reads 3.9
constexpr uint32_t kDark = 1;                                   // 2.14 GB/s: the memory's lowest speed, so 0 would save nothing and leave the GPU without

// Waiting for the memory counts as busy, so a GPU that got too little asks for more by itself.
constexpr Memory memory(const Rule &r, const Row &row, const Need &n)
{
    const uint32_t crowded = n.saving && r.crowded < 35 ? 35 : r.crowded;
    const bool full = !n.hot && n.busy >= (n.full ? r.relaxed + (crowded - r.crowded) : crowded);
    uint32_t level = row.usual;
    if (!n.hot) {
        const uint32_t least = !n.saving && (full || (r.fullMemory && (n.moving || n.fast))) ? 11 : full || (r.fullMemory && n.moving) ? 9 : 0;
        if (level < least) level = least;
    }
    if (const uint32_t least = n.dark ? kDark : kPanel; level < least) level = least;
    return {level < row.most ? level : row.most, full};
}

// ---- the highest clock the heat allows, asked twice a second ----

constexpr int32_t kNoTemperature = -1000;
struct Heat { int32_t gpu, processors, battery; };              // tenths of a degree
struct Levels { uint32_t least, warm, sustained, top; };        // of the clock: the lowest there is, 826 MHz, 967 MHz, the highest

// NOW: the last answer. From 96 C in the GPU, 98 C in the processors or 44.5 C in the battery on it goes down by two levels, to the lowest while it stays
// that hot (as Android may at its own limit); from 88 C or 42.5 C on towards 826 MHz; from 82 C or 40.5 C on towards 967 MHz; up again one level at a
// time once all are cool. Without a sensor of its own the GPU counts as warm as the processors; when nobody knows, as warm: towards 826 MHz.
constexpr uint32_t allowed(uint32_t now, const Heat &h, const Levels &l)
{
    const int32_t die = h.gpu > kNoTemperature ? h.gpu : h.processors;
    const auto towards = [now](uint32_t goal) { return now > goal ? now - 1 : now < goal ? now + 1 : now; };
    if (die >= 960 || h.processors >= 980 || h.battery >= 445) return now > l.least + 2 ? now - 2 : l.least;
    if (die >= 880 || h.battery >= 425 || die <= kNoTemperature) return towards(l.warm);
    if (die >= 820 || h.battery >= 405) return towards(l.sustained);
    if (die <= 780 && h.processors < 850 && h.battery < 395 && now < l.top) return now + 1;
    return now < l.warm ? now + 1 : now;
}

// ---- debug.baldur_gpu_clock: what a measurement has to know next to its watts ----
// On 29 December 10.4 W became 7.1 W with a new image, and nothing had been saved: the battery was 6 degrees warmer and allowed() held the clock at 902 MHz.

struct Live {
    uint32_t mhz, allowed, highest, memory;                     // the clock now, what the heat allows, the highest there is; the memory's level
    uint32_t guard;                                             // baldur-gpu-guard: the protections nobody has refused
    int32_t gpu, processors, battery;                           // tenths of a degree
    uint64_t ms, mhzMs;                                         // since the start, with the GPU's power on: two readings give the clock's average between them
};

// PRINT: snprintf. The length without the closing zero, as snprintf counts it.
template <typename Print> int tell(const Live &l, char *text, size_t room, Print print)
{
    const auto tenth = [](int32_t t) { return unsigned((t < 0 ? -t : t) % 10); };
    const auto sign = [](int32_t t) { return t < 0 ? "-" : ""; };
    const auto whole = [](int32_t t) { return unsigned((t < 0 ? -t : t) / 10); };
    return print(text, room, "%u MHz, heat allows %u of %u; memory level %u; protections %u; GPU %s%u.%u C, processors %s%u.%u C, battery %s%u.%u C; total %llu ms, %llu MHz ms",
                 l.mhz, l.allowed, l.highest, l.memory, l.guard, sign(l.gpu), whole(l.gpu), tenth(l.gpu), sign(l.processors), whole(l.processors), tenth(l.processors),
                 sign(l.battery), whole(l.battery), tenth(l.battery), (unsigned long long)l.ms, (unsigned long long)l.mhzMs);
}

}  // namespace baldur_gpu_clock

extern "C" volatile uint32_t baldur_gpu_floors;
extern "C" volatile uint32_t baldur_gpu_dark;
void baldur_gpu_clock_now(baldur_gpu_clock::Live *live);        // IcelandGpuPower.cpp
void baldur_gpu_clock_start();      // the boot word baldur-gpu-floors and the two switches of a running system
