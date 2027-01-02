// SPDX-License-Identifier: BSD-2-Clause-Patent
// Which clock level a cluster needs for what it does right now. Nothing here touches hardware (tests/load_policy.cpp).
// Up at once, down only after a while of less: a picture that comes too late is seen, a few milliseconds at too high a clock are not.
#pragma once
#include <stdint.h>
#include "../BaldurPlatform/Patience.h"

namespace baldur_load {

constexpr uint32_t kFull = 900;         // per mille: nobody knows how much more a core this busy could use
constexpr uint32_t kComfort = 700;      // a core is given a clock at which it is this busy
constexpr uint32_t kPatience = 5;       // looks (100 ms)
constexpr uint32_t kBackground = 1420;  // MHz: what background work gets at most, when nobody waits for anything else (small cores: level 9, 1440 measured)

struct Shape {                          // the levels' clocks lie close to a line: MHz = base + step * level
    uint32_t base, step;
    uint32_t mhz(uint32_t level) const { return base + step * level; }
    uint32_t level(uint32_t mhz) const { return mhz <= base ? 1 : (mhz - base + step - 1) / step; }
};
// Measured on the tablet (measuredMHz): cluster 0 level 9: 1440, 15: 2111, 21: 2899, 27: 3628; cluster 1 level 8: 1745, 16: 3126, 20: 3853,
// 26: 4386. Between them the line is at or below the real clock, so a level is never too low.
constexpr Shape kShape[2] = {{340, 121}, {571, 146}};

struct Look {
    uint32_t top, limit;                // the highest level, and the one temperature, battery and Low Power Mode allow
    uint32_t busy;                      // per mille of the last look, of the cluster's busiest core
    bool lit, touched, moving;          // the panel; a finger within the last second; pictures keep coming
    bool boost = false;                 // baldur-cpu-boost: a finger or pictures take the highest level allowed, at once
    uint8_t floors = 0;                 // debug.baldur_cpu_floors: 0 as always, 1 lower floors, 2 hardly any (by the work alone)
    uint8_t chase = 0;                  // PictureChase.h: percent of the top level that made more pictures; 0: none
    uint32_t waited = ~0u;              // as busy, but without the work nobody waits for (kernel patch 0156); more than busy: it all counts
};
constexpr uint8_t kFloors[3][4] = {{20, 78, 58, 30}, {20, 50, 30, 15}, {4, 4, 4, 4}};   // percent of the top level: dark, touched, moving, still

// The level that is kept however little there is to do.
inline uint32_t least(const Look &l)
{
    if (l.boost && l.lit && (l.touched || l.moving)) return l.limit ? l.limit : 1;
    const uint8_t *f = kFloors[l.floors < 3 ? l.floors : 0];
    const uint32_t usual = !l.lit ? f[0] : l.touched ? f[1] : l.moving ? f[2] : f[3], percent = l.lit && l.chase > usual ? l.chase : usual;
    const uint32_t level = l.top * percent / 100;
    return level ? level : 1;
}

class Governor {
    uint32_t calm = 0, most = 0;

public:
    uint32_t next(const Shape &shape, uint32_t now, const Look &l)
    {
        const auto needs = [&](uint32_t busy) { return busy >= kFull ? l.top : shape.level(uint32_t(uint64_t(shape.mhz(now)) * busy / kComfort)); };
        uint32_t want = needs(l.busy);
        if (const uint32_t slow = shape.level(kBackground); l.waited < l.busy && want > slow) want = needs(l.waited) > slow ? needs(l.waited) : slow;
        if (const uint32_t floor = least(l); want < floor) want = floor;
        if (want >= now) calm = most = 0;
        else {
            if (want > most) most = want;
            if (++calm < kPatience) want = now;
            else want = now - most > 1 ? most : now, calm = most = 0;       // one level less is not worth a message
        }
        return want < l.limit ? want : l.limit ? l.limit : 1;
    }
};

// When a cluster is asked for another level. Refused ones: 20 in a row, then after ever longer pauses, up to a minute. But not when it runs above what the
// temperature allows: that is asked again four times a second for as long as it takes.
class Asking {
    baldur::Patience patience{20, 5000, 60000};
    uint64_t tried = 0;
    static constexpr uint32_t kHot = 250;                               // ms

public:
    bool due(uint32_t want, uint32_t set, uint32_t limit, uint64_t now) const
    {
        return want != set && (patience.ask(now) || (set > limit && now - tried >= kHot));
    }
    bool failing() const { return patience.failing(); }
    baldur::Patience::News heard(bool taken, uint64_t now) { return tried = now, patience.heard(taken, now); }
};

// Both clusters, each with a patience of its own: one that refuses must not keep the other from being slowed down. top: the highest level, 0 for a cluster
// without levels. limit: what the temperature allows. set: what the cluster has. send(cluster, level): whether it was taken. told(cluster, level, taken,
// first, news): for the log; first: the one before was taken.
template <typename Send, typename Told>
void askBoth(Asking (&asking)[2], const uint32_t (&top)[2], const uint32_t (&limit)[2], const uint32_t (&want)[2], uint32_t (&set)[2], uint64_t now, Send send,
             Told told)
{
    for (unsigned d = 0; d < 2; ++d) {
        if (!top[d] || !asking[d].due(want[d], set[d], limit[d], now)) continue;
        const bool first = !asking[d].failing(), taken = send(d, want[d]);
        if (taken) set[d] = want[d];
        told(d, want[d], taken, first, asking[d].heard(taken, now));
    }
}

// Whether a message's result settles the question: done, or SCMI's not supported, invalid, denied, not found (-1 to -4). Busy, a hardware or transport
// error, our own -22 and -110 (no sensible reply, none at all) do not.
constexpr bool settles(int result) { return result <= 0 && result >= -4; }

// Asks until there is an answer: 20 times four times a second, then after ever longer pauses, up to a minute. ask(): whether there was one, also "no".
// pause(ms, silent): waits; silent once, when the quick tries are used up. For the start of the clocks' thread: if it gave up, nobody would slow hot processors.
template <typename Ask, typename Pause> void untilAnswered(Ask ask, Pause pause)
{
    baldur::Patience patience(20, 5000, 60000);
    for (uint64_t now = 0; !ask();) {
        const bool silent = patience.heard(false, now) == baldur::Patience::News::Silent;
        const uint32_t ms = patience.ask(now) ? 250 : patience.left(now);
        pause(ms, silent);
        now += ms;
    }
}

// ms until the next look. With no display lit and hardly anything to do, a look costs more than it can find: it wakes a core that slept. Work that begins
// then waits a quarter of a second for a higher clock, once. calm: low clocks and no pictures. busiest: per mille of the busiest core in the last look.
constexpr uint32_t kDarkQuiet = 300;
constexpr uint32_t lookMs(bool dark, bool calm, uint32_t busiest) { return !calm ? 20 : dark && busiest < kDarkQuiet ? 250 : 40; }

// Busy per mille from a core's idle time over the last look. The two are read at slightly different moments.
inline uint32_t busyOf(uint64_t idleBefore, uint64_t idleNow, uint64_t span)
{
    const uint64_t idle = idleNow > idleBefore ? idleNow - idleBefore : 0;
    return !span ? 0 : idle >= span ? 0 : uint32_t((span - idle) * 1000 / span);
}

// Per mille of the last look that a core spent on background work, and what is left of its busy time. Both are measured apart, a little of one may be in the other.
inline uint32_t shareOf(uint64_t before, uint64_t now, uint64_t span)
{
    const uint64_t d = now > before ? now - before : 0;
    return !span ? 0 : d >= span ? 1000 : uint32_t(d * 1000 / span);
}
constexpr uint32_t waitedOf(uint32_t busy, uint32_t background) { return busy > background ? busy - background : 0; }

// Whether the two big cores have the night off: while no display is lit there is little to do, and every little thing that wakes one of them wakes its
// whole cluster (50 mW for a cluster 1 % busy, measured 2026-12-28; Android leaves it asleep). They go once it has been dark and quiet for a while, and are
// back at once with the light, or when the small cores have more than they can do.
class BigCores {
    uint64_t quietSince = 0, crowdedSince = 0;                          // 0: it is not
    bool off = false;

public:
    static constexpr uint64_t kQuiet = 5000, kCrowded = 200;            // ms
    static constexpr uint32_t kCrowd = 800, kSpare = 500;               // per mille of all small cores together
    // crowd: that busy the small cores are on average. now: any clock in ms, never 0.
    bool rest(bool allowed, bool lit, uint32_t crowd, uint64_t now)
    {
        if (!allowed || lit) quietSince = crowdedSince = 0, off = false;
        else if (crowd >= kCrowd) {
            quietSince = 0;
            if (!crowdedSince) crowdedSince = now;
            if (now - crowdedSince >= kCrowded) off = false;
        } else {
            crowdedSince = 0;
            if (crowd >= kSpare) quietSince = 0;
            else if (!quietSince) quietSince = now;
            else if (now - quietSince >= kQuiet) off = true;
        }
        return off;
    }
};

}  // namespace baldur_load
