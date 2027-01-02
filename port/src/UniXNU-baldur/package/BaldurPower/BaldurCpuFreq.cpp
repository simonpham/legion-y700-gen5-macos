// SPDX-License-Identifier: BSD-2-Clause-Patent
// TB323FU (SM8850P) CPU clocks for macOS: the firmware leaves both clusters at a low level and nothing else in XNU raises it.
// SCMI performance protocol (0x13) to the power processor, as Linux does it on this tablet (live device tree: qcom,pdp-scmi, tx
// mailbox qcom,pdp0@19980000 channel 0, shared memory pdp-sram@81f08000 + 0x100). Addresses, message layout and temperature sensors
// as in UniXNU-iceland's IcelandCpuFreqProbe.cpp, which runs them on the same SoC; checked against this tablet's own tree.
// Cluster 0 takes the standard LEVEL_SET message; cluster 1 (cpu6-7, its own power processor) accepts that message without following it
// (m3-log17), so it gets its level through the fast channel the firmware describes, as Linux does. A cluster is raised only while its
// temperature sensors answer, gives levels back from 93 C (the chip's own limit is 105 C, the vendor's last one 115) and stays lower while the battery, which is what
// the hand on the back feels, is warm (HeatLimit.h). With the panel off both clusters go to a third of the top, in Low Power Mode to about 2.2 GHz.
// Below what the temperature allows the clocks follow the work (LoadPolicy.h): 50 times a second the busiest core of each cluster decides, a
// finger on the glass or pictures that keep coming hold them higher. Before that they stood at the highest allowed level all the time, 2.9 and
// 3.9 GHz with the cores 90 % idle, and the resting chip had 60 C and more (log 49).
// Boot arguments: baldur-cpu: 0 off, 1 only read, otherwise the ceiling in percent of the top level (default 100). baldur-cpu-load: 0 or absent
// as before, 1 only counts, 2 on (needs baldur-cpuidle, which counts the idle time); sysctl debug.baldur_cpu_load changes it.
// baldur-cpu-boost=1 (sysctl debug.baldur_cpu_boost): while a finger is on the glass or pictures keep coming, both clusters take the highest level
// the temperature allows and the memory its top rung, from the first picture on (the display driver's baldur_cpu_moved); an experiment after
// round 67, where the clocks held high all the time took the small late pictures away. baldur-cpu-ab=<s>: on and off in turns, the GPU's iceland-gpu-burst-busy with it, each with a line about clocks, temperatures and the
// battery's power.
// baldur-cpu-chase=1 (sysctl debug.baldur_cpu_chase): higher clocks for as long as they make more pictures (PictureChase.h), unless the heat holds the clocks
// down; 2 to 6: its steps 1 to 5 for as long as pictures come, for measuring, below the heat's limit as everything is, but they do not stand back.
// debug.baldur_cpu_pictures says what it does.
// baldur-cpu-background=1 (sysctl debug.baldur_cpu_background): work nobody waits for (Spotlight's index, backups, photo analysis) does not raise the clocks.
// baldur-cpu-night=1 (sysctl debug.baldur_cpu_night): the two big cores rest while no display is lit (LoadPolicy.h, BigCores).
#include <IOKit/IODeviceMemory.h>
#include <IOKit/IOLib.h>
#include <kern/clock.h>
#include <kern/thread.h>
#include <pexpert/pexpert.h>
#include <stdint.h>
#include <sys/sysctl.h>
#include "../BaldurPlatform/BaldurSwitch.h"
#include "../BaldurPlatform/Patience.h"
#include "../BaldurQcom/Scmi.h"
#include "HeatLimit.h"
#include "LoadPolicy.h"
#include "PictureChase.h"

extern "C" void baldur_cpufreq_start(void);
extern "C" int32_t iceland_soc_max_temp_deci(void);   // read by the GPU's clock policy
extern "C" int32_t iceland_battery_temp_deci(void) __attribute__((weak_import));
extern "C" void baldur_cpu_rest(bool on);              // the panel is off (true) or on
extern "C" void baldur_cpu_touched(void);              // a finger after a pause (BaldurIdle)
extern "C" void baldur_cpu_moved(void);                // the first picture after a pause (BaldurGopDisplay, PanelPace.cpp)
extern "C" bool baldur_load_follows(void);             // for the GPU's clocks (adreno840): false in the "at the limit" turns of baldur-cpu-ab
extern "C" bool baldur_idle_times(unsigned long long idle[8], unsigned long long *now, unsigned long long *touched) __attribute__((weak_import));   // BaldurIdle
extern "C" unsigned baldur_idle_level(void) __attribute__((weak_import));
extern "C" int baldur_idle_power(void) __attribute__((weak_import));
extern "C" uint32_t baldur_pace_count(void) __attribute__((weak_import));   // BaldurGopDisplay: pictures shown so far
extern "C" void baldur_memory_start(void);              // BaldurMemory.cpp
extern "C" uint32_t baldur_pace_last(uint64_t *us) __attribute__((weak_import));        // the same, and when the last of them came
extern "C" unsigned native_legacy_refresh_hz(void) __attribute__((weak_import));        // BaldurGopDisplay: the panel's rate
extern "C" void baldur_memory_look(const uint32_t mhz[2], const uint32_t busy[2], bool lit, bool touched, bool moving, bool saving, bool boost, uint8_t floors,
                                   uint8_t chase);
extern "C" volatile uint32_t iceland_pm_lpm;           // macOS's Low Power Mode (BaldurPlatform; else the GPU driver's stand-in, 0)
extern "C" void baldur_background_times(uint64_t *times, unsigned int count, uint64_t *now) __attribute__((weak_import));     // kernel patch 0156
extern "C" processor_t cpu_to_processor(int cpu);
extern "C" bool baldur_dp_live(void);                    // package/BaldurDp: a picture on a monitor
extern "C" processor_t thread_bind(processor_t processor);
// osfmk/kern/processor.h: where threads may run, as far as the power management is concerned (Apple's, which this board has not). Threads bound to a core
// still get it, and the kernel takes the others back by itself when it starves. Reason 4: REASON_CLPC_USER of kern_types.h's processor_reason_t.
extern "C" void sched_perfcontrol_update_recommended_cores_reason(uint64_t cores, unsigned reason, uint32_t flags);

namespace {

constexpr uint32_t kTx = 0x100;                          // request area in the shared memory
constexpr uint32_t kDoorbell = 0x104;                    // mailbox channel 0, command word
constexpr uint64_t kSensorBase[2] = {0x0c22a000, 0x0c22c000};   // tsens1: cpu0-5, tsens3: cpu6-7
constexpr uint32_t kSensors[2] = {12, 4};
constexpr int kNoTemp = baldur_load::Heat::kNoTemp;
constexpr uint32_t kSaving[2] = {62, 52};                // percent of the top level in Low Power Mode, about 2.2 GHz; as UniXNU-iceland

volatile uint32_t *gSensor[2];
uint32_t gPercent = 100;
volatile uint32_t gMeasured, gMeasuring;   // MHz of cpu6
volatile uint32_t gRest;
bool resting() {return __atomic_load_n(&gRest, __ATOMIC_ACQUIRE) && !baldur_dp_live();}      // the panel is dark and no monitor shows anything
struct Fast {
    volatile uint32_t *level, *bell;
    uint32_t set, keep;
} gFast[2];

uint64_t milliseconds()
{
    uint64_t ns = 0;
    absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
    return ns / 1000000;
}
volatile uint32_t *mapWindow(uint64_t pa, uint64_t size)
{
    IODeviceMemory *m = IODeviceMemory::withRange(pa, size);
    IOMemoryMap *map = m ? m->map(kIOMapAnywhere | kIOMapInhibitCache) : nullptr;
    OSSafeReleaseNULL(m);
    return map ? reinterpret_cast<volatile uint32_t *>(map->getVirtualAddress()) : nullptr;
}
uint32_t rd(volatile uint32_t *w, uint32_t off)
{
    const uint32_t v = w[off / 4];
    __asm__ volatile("dsb ld" ::: "memory");
    return v;
}
void wr(volatile uint32_t *w, uint32_t off, uint32_t v)
{
    w[off / 4] = v;
    __asm__ volatile("dsb sy" ::: "memory");
}

// One message to the power processor (BaldurQcom/Scmi.h).
baldur_scmi::Channel<baldur_scmi::Mapped> gAsked;
int message(uint32_t protocol, uint32_t id, const uint32_t *args, unsigned count, uint32_t *out, unsigned outMax)
{
    return gAsked.message(protocol, id, args, count, out, outMax);
}
int levelOf(uint32_t domain)
{
    uint32_t level[1];
    return message(0x13, 8, &domain, 1, level, 1) ? -1 : int(level[0]);
}
// PERFORMANCE_DESCRIBE_FASTCHANNEL for LEVEL_SET: where the level goes and which doorbell says so. Only the two mailbox pages of the
// live device tree (pdp0, pdp1) and the shared memory are accepted.
void findFast(uint32_t domain)
{
    const uint32_t args[2] = {domain, 7};
    uint32_t a[11];
    const int rc = message(0x13, 0xb, args, 2, a, 11);
    const uint64_t level = a[2] | uint64_t(a[3]) << 32, bell = a[5] | uint64_t(a[6]) << 32;
    IOLog("BALDUR Cpu: cluster %u fast channel rc=%d attributes=%#x level %#llx (%u) doorbell %#llx set %#x keep %#x\n", domain, rc, a[0],
          (unsigned long long)level, a[4], (unsigned long long)bell, a[7], a[9]);
    auto known = [](uint64_t pa) {
        return !(pa & 3) && ((pa >= 0x19980000 && pa < 0x19980300) || (pa >= 0x1a980000 && pa < 0x1a980300) || (pa >= 0x81f08000 && pa < 0x81f09000));
    };
    const bool rings = a[0] & 1u;
    if (rc || a[4] != 4 || !known(level) || (rings && (!known(bell) || ((a[0] >> 1) & 3u) != 2 || a[8] || a[10]))) return;
    volatile uint32_t *page = mapWindow(level & ~0xfffull, 0x1000), *bells = rings ? mapWindow(bell & ~0xfffull, 0x1000) : nullptr;
    if (!page || (rings && !bells)) return;
    gFast[domain].bell = rings ? bells + (bell & 0xfff) / 4 : nullptr;
    gFast[domain].set = a[7];
    gFast[domain].keep = a[9];
    gFast[domain].level = page + (level & 0xfff) / 4;
}
bool setLevel(uint32_t domain, uint32_t level)
{
    if (const Fast &f = gFast[domain]; f.level) {
        wr(f.level, 0, level);
        if (f.bell) wr(f.bell, 0, f.set | (f.keep ? rd(f.bell, 0) & f.keep : 0));
        return true;
    }
    const uint32_t args[2] = {domain, level};
    uint32_t none[1];
    return message(0x13, 7, args, 2, none, 1) == 0;
}

int hottest(unsigned domain)   // 0.1 C, or kNoTemp
{
    int best = kNoTemp;
    for (uint32_t i = 0; gSensor[domain] && i < kSensors[domain]; ++i) {
        const uint32_t v = rd(gSensor[domain], 0xa0 + 4 * i);
        const int t = int32_t((v & 0xfffu) << 20) >> 20;
        if ((v & (1u << 21)) && t > best) best = t;
    }
    return best > 0 && best < 1300 ? best : kNoTemp;
}

unsigned measuredMHz(unsigned *cpu)   // of the CPU this runs on: a chain of dependent one-cycle additions
{
    uint64_t best = ~0ull;
    *cpu = 0;
    for (unsigned n = 0; n < 5; ++n) {
        uint64_t x = 1, left = 100000;
        const uint64_t start = mach_absolute_time();
        __asm__ volatile("1: add %0,%0,%0,lsl #0\n add %0,%0,%1\n add %0,%0,%1\n add %0,%0,%1\n add %0,%0,%1\n add %0,%0,%1\n"
                         " add %0,%0,%1\n add %0,%0,%1\n subs %1,%1,#1\n b.ne 1b\n" : "+r"(x), "+r"(left) :: "cc");
        uint64_t ns = 0;
        absolutetime_to_nanoseconds(mach_absolute_time() - start, &ns);
        if (ns && ns < best) best = ns;
        *cpu = unsigned(cpu_number());
    }
    return unsigned(800000ull * 1000 / best);
}

// ---- as much clock as the work needs ----

volatile uint32_t gLoad;                                 // baldur-cpu-load
uint32_t gLoadAb;
volatile uint32_t gBoost;                                // baldur-cpu-boost
volatile uint32_t gMoved;                                // counted up by baldur_cpu_moved
struct sysctl_oid gBoostOid, gDrawOid;

volatile uint32_t gFloors;                              // debug.baldur_cpu_floors
struct sysctl_oid gFloorsOid;
volatile uint32_t gChase;                               // baldur-cpu-chase, debug.baldur_cpu_chase
struct sysctl_oid gChaseOid, gPicturesOid;
struct { volatile uint32_t step, rate, tries, helped, left, back, work; } gChased;    // for debug.baldur_cpu_pictures: the worker's last word
volatile uint32_t gNight;                               // baldur-cpu-night, debug.baldur_cpu_night: the big cores rest while it is dark
struct sysctl_oid gNightOid;
volatile uint32_t gBackground;                          // baldur-cpu-background, debug.baldur_cpu_background
struct sysctl_oid gBackgroundOid, gBackgroundMsOid;

int turn(struct sysctl_oid *oid, struct sysctl_req *request, volatile uint32_t &what, uint32_t highest)
{
    int changed;
    uint32_t wanted;
    const int error = baldur_switch::number(oid, request, __atomic_load_n(&what, __ATOMIC_RELAXED), 0, highest, &wanted, &changed);
    if (!error && changed) __atomic_store_n(&what, wanted, __ATOMIC_RELAXED);
    return error;
}
int floorsSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request) { return turn(oid, request, gFloors, 2); }

// debug.baldur_draw: the milliwatts the whole tablet takes now, 0 if not known. The battery's driver asks for them every few seconds.
int drawSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    int changed = 0;
    int32_t draw = baldur_idle_power ? baldur_idle_power() : 0;
    return sysctl_io_number(request, draw, sizeof draw, &draw, &changed);
}

int boostSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request) { return turn(oid, request, gBoost, 1); }
int loadSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request) { return turn(oid, request, gLoad, 2); }
int chaseSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request) { return turn(oid, request, gChase, 1 + baldur_load::kChaseTop); }
int picturesSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    char text[256];
    const auto get = [](const volatile uint32_t &v) { return __atomic_load_n(&v, __ATOMIC_RELAXED); };
    const int n = baldur_load::tell({get(gChased.step), get(gChased.rate), get(gChased.tries), get(gChased.helped), get(gChased.left),
                                     baldur_load::Chase::Back(get(gChased.back)), get(gChased.work)}, text, sizeof text, snprintf);
    return SYSCTL_OUT(request, text, size_t(n < int(sizeof text) ? n : int(sizeof text) - 1) + 1);
}
int nightSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request) { return turn(oid, request, gNight, 1); }
struct sysctl_oid gLoadOid;
int backgroundSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request) { return turn(oid, request, gBackground, 1); }
int backgroundMsSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    uint64_t times[8] = {}, now = 0;
    if (!baldur_background_times) return ENOTSUP;
    baldur_background_times(times, 8, &now);
    char text[160];
    int n = 0;
    for (uint64_t &t : times) {
        uint64_t ns = 0;
        absolutetime_to_nanoseconds(t, &ns);
        if (n < int(sizeof text)) n += snprintf(text + n, sizeof text - size_t(n), "%s%llu", n ? " " : "", ns / 1000000);
    }
    return SYSCTL_OUT(request, text, size_t(n < int(sizeof text) ? n : int(sizeof text) - 1) + 1);
}

baldur_load::BigCores gBig;                              // the worker's own, as the next one
bool gBigRest;                                           // the scheduler has been told to leave them alone
void bigCores(bool allowed, bool lit, uint32_t crowd)
{
    const bool off = gBig.rest(allowed, lit, crowd, milliseconds() + 1);
    if (off == gBigRest) return;
    gBigRest = off;
    sched_perfcontrol_update_recommended_cores_reason(off ? 0x3full : ~0ull, 4, 0);
    static uint32_t told;
    if (++told <= 20) IOLog("BALDUR Cpu: the two big cores %s; the small ones are %u per mille busy\n", off ? "rest" : "are back", crowd);
}

struct Load {
    baldur_load::Governor governor[2];
    baldur_load::Chase chase;
    baldur_load::Chase::Back back;                       // whether it stood back in the last look,
    uint32_t step;                                       // and its step
    unsigned long long idle[8], at, counted;             // of the last look; counted: when the pictures were
    uint32_t pictures, movedSeen;                        // movedSeen: gMoved at the last look
    unsigned long long movingUntil;                      // a first picture after a pause counts as moving until then
    bool known, moving, governed, fresh;                 // fresh: a finger within the last second
    uint32_t most[2], crowd;                             // per mille of the busiest core of each cluster in that look; of the six small ones on average
    uint64_t patient[8], patientAt;                      // background work of each core and when it was read, in mach_absolute_time's units
    // since the last report: weighted with the time of each look; temperatures and powers: how many there are, and their sums
    uint64_t span, levels[2], busy[2], unhurried[2], top, powers, begun, warm[2], night;     // night: the big cores rested
    uint32_t moves, lines, boosted;                      // boosted: looks in which the boost set the floor
    uint32_t looks, fingers, pictured;                   // looks since the last report, and those with a finger / with pictures coming
    int64_t milliwatts;

    // False: nobody counts the idle time, or nothing happened since the last look.
    bool look(const uint32_t top_[2], const uint32_t allow[2], const uint32_t now[2], const baldur_load::Heat &heat, bool lit, uint32_t want[2])
    {
        unsigned long long idleNow[8], t, touched;
        if (!baldur_idle_times || !baldur_idle_times(idleNow, &t, &touched)) return known = false;
        constexpr uint64_t kSecond = 19200000;
        const uint64_t passed = t - at;
        const bool usable = known && passed > kSecond / 1000 && passed < kSecond;
        most[0] = most[1] = 0;
        uint32_t small = 0, all = 0, waited[2] = {}, background[2] = {};
        uint64_t patientNow[8] = {}, patientTime = 0;
        fresh = t - touched < kSecond;
        if (known && !usable && passed < kSecond) return false;
        if (baldur_background_times) baldur_background_times(patientNow, 8, &patientTime);
        const bool slow = __atomic_load_n(&gBackground, __ATOMIC_RELAXED) != 0;
        for (unsigned n = 0; n < 8; ++n) {
            const uint32_t b = baldur_load::busyOf(idle[n], idleNow[n], passed), q = baldur_load::shareOf(patient[n], patientNow[n], patientTime - patientAt);
            const uint32_t w = baldur_load::waitedOf(b, q);
            if (b > most[n >= 6]) most[n >= 6] = b;
            if (w > waited[n >= 6]) waited[n >= 6] = w;
            if (q > background[n >= 6]) background[n >= 6] = q;
            if (n < 6) small += slow ? w : b;                // the big cores do not come back in the dark for work that nobody waits for
            all += b;
            idle[n] = idleNow[n];
            patient[n] = patientNow[n];
        }
        patientAt = patientTime;
        crowd = small / 6;
        at = t;
        known = true;
        if (baldur_pace_count && t - counted >= kSecond / 5) {
            const uint32_t p = baldur_pace_count();
            moving = uint64_t(p - pictures) * kSecond >= 30 * (t - counted);        // 30 a second or more
            pictures = p;
            counted = t;
        }
        if (const uint32_t m = __atomic_load_n(&gMoved, __ATOMIC_RELAXED); m != movedSeen) movedSeen = m, movingUntil = t + kSecond / 4;
        if (t < movingUntil) moving = true;
        if (!usable) return false;
        span += passed;
        if (gBigRest) night += passed;
        const bool boost = __atomic_load_n(&gBoost, __ATOMIC_RELAXED) != 0;
        if (boost && lit && (fresh || moving)) ++boosted;
        const uint8_t floors = uint8_t(__atomic_load_n(&gFloors, __ATOMIC_RELAXED));
        if (baldur_pace_last && native_legacy_refresh_hz) {
            const uint32_t mode = __atomic_load_n(&gChase, __ATOMIC_RELAXED);
            uint64_t shown = 0;
            const uint32_t p = baldur_pace_last(&shown);
            step = chase.next({milliseconds() + 1, p, shown, native_legacy_refresh_hz(), all,
                               mode == 1 && lit && !__atomic_load_n(&iceland_pm_lpm, __ATOMIC_RELAXED), heat.holds()});
            if (mode > 1) step = moving && lit ? mode - 1 : 0;
            stands(mode == 1 ? chase.back() : baldur_load::Chase::Back::No, heat);
            __atomic_store_n(&gChased.step, step, __ATOMIC_RELAXED);
            __atomic_store_n(&gChased.rate, chase.rate(), __ATOMIC_RELAXED);
            __atomic_store_n(&gChased.tries, chase.tries(), __ATOMIC_RELAXED);
            __atomic_store_n(&gChased.helped, chase.helped(), __ATOMIC_RELAXED);
            __atomic_store_n(&gChased.work, chase.work(), __ATOMIC_RELAXED);
        }
        ++looks;
        if (fresh) ++fingers;
        if (moving) ++pictured;
        for (unsigned d = 0; d < 2; ++d) {
            levels[d] += passed * now[d];
            busy[d] += passed * most[d];
            unhurried[d] += passed * background[d];
            want[d] = governor[d].next(baldur_load::kShape[d], now[d], {top_[d], allow[d], most[d], lit, fresh, moving, boost, floors,
                                                                                    baldur_load::kChase[step].percent, slow ? waited[d] : ~0u});
        }
        if (now[1] >= allow[1]) top += passed;
        return true;
    }
    void stands(baldur_load::Chase::Back now, const baldur_load::Heat &heat)
    {
        using Back = baldur_load::Chase::Back;
        __atomic_store_n(&gChased.left, heat.left(), __ATOMIC_RELAXED);
        __atomic_store_n(&gChased.back, uint32_t(now), __ATOMIC_RELAXED);
        static uint32_t told;
        if (now != back && now != Back::Cooling && told < 20) {
            ++told;
            IOLog("BALDUR Cpu: the picture chase %s; the processors have %d and %d tenths of a degree, the battery leaves %u%% of the clocks\n",
                  now == Back::No ? "may go on" : now == Back::Battery ? "stands back, the battery is too warm" : "stands back, the processors are too hot",
                  heat.last()[0], heat.last()[1], heat.left());
        }
        back = now;
    }
    void report(const uint32_t top_[2], const int temperature[2])
    {
        if (!span) return;
        const uint32_t l0 = uint32_t(levels[0] * 10 / span), l1 = uint32_t(levels[1] * 10 / span);
        IOLog("BALDUR Load: %llu s %s, idle level %u: levels %u.%u/%u and %u.%u/%u on average, cluster 1 at its limit %llu%% of the time, busiest core %llu and %llu per mille, background work %llu and %llu%s, "
              "now %d.%d and %d.%d C, on average %llu and %llu, the tablet takes %lld mW, %u changes, boost %u in %u looks, floors %u, a finger in %u%% of the looks, pictures in %u%%, big cores resting %llu%% of the time\n",
              span / 19200000, governed ? "by the work" : "at the limit",
              baldur_idle_level ? baldur_idle_level() : 0, l0 / 10, l0 % 10, top_[0], l1 / 10, l1 % 10, top_[1], top * 100 / span, busy[0] / span, busy[1] / span,
              unhurried[0] / span, unhurried[1] / span, __atomic_load_n(&gBackground, __ATOMIC_RELAXED) ? " (slow)" : "",
              temperature[0] / 10, temperature[0] % 10, temperature[1] / 10, temperature[1] % 10, warm[0] / (begun ? begun : 1) / 10,
              warm[1] / (begun ? begun : 1) / 10, powers ? milliwatts / int64_t(powers) : 0, moves, __atomic_load_n(&gBoost, __ATOMIC_RELAXED), boosted,
              __atomic_load_n(&gFloors, __ATOMIC_RELAXED), looks ? fingers * 100 / looks : 0, looks ? pictured * 100 / looks : 0, night * 100 / span);
        ++lines;
        boosted = 0;
        looks = fingers = pictured = 0;
        span = levels[0] = levels[1] = busy[0] = busy[1] = unhurried[0] = unhurried[1] = top = powers = warm[0] = warm[1] = begun = night = 0;
        milliwatts = 0;
        moves = 0;
    }
} gLoads;

void measureBig(void *, wait_result_t)   // in its own thread: temperature control must not wait for a big core
{
    unsigned cpu;
    (void)thread_bind(cpu_to_processor(6));
    (void)thread_block(THREAD_CONTINUE_NULL);
    const unsigned mhz = measuredMHz(&cpu);
    if (cpu == 6) __atomic_store_n(&gMeasured, mhz, __ATOMIC_RELAXED);
    (void)thread_bind(PROCESSOR_NULL);
    __atomic_store_n(&gMeasuring, 0, __ATOMIC_RELEASE);
    (void)thread_terminate(current_thread());
}

void worker(void *, wait_result_t)
{
    unsigned fast = 0;                                   // baldur-fast bit 1: the cores leave the boot loader's level 1.4 s earlier
    (void)PE_parse_boot_argn("baldur-fast", &fast, sizeof(fast));
    IOSleep(fast & 2 ? 50 : 1500);
    volatile uint32_t *const shared = mapWindow(0x81f08000, 0x1000), *const mailbox = mapWindow(0x19980000, 0x1000);
    if (shared && mailbox) gAsked.area = {shared + kTx / 4, mailbox + kDoorbell / 4};
    for (unsigned d = 0; d < 2; ++d) gSensor[d] = mapWindow(kSensorBase[d], 0x1000);
    uint32_t base[1], perf[1], attributes[1], levels[2][8];
    int rc = -12, described[2] = {-12, -12};
    if (gAsked.area.request && gAsked.area.rd(baldur_scmi::kStatus) != ~0u)
        baldur_load::untilAnswered([&] {
            if ((rc = message(0x10, 0, nullptr, 0, base, 1)) || (rc = message(0x13, 0, nullptr, 0, perf, 1)) ||
                (rc = message(0x13, 1, nullptr, 0, attributes, 1)))
                return baldur_load::settles(rc);
            for (uint32_t d = 0; d < 2; ++d)
                if (!baldur_load::settles(described[d] = message(0x13, 3, &d, 1, levels[d], 8))) return rc = described[d], false;
            return true;
        }, [&](uint32_t ms, bool quiet) {
            if (quiet) IOLog("BALDUR Cpu: the firmware does not answer (%d); asked again, ever more seldom\n", rc);
            IOSleep(ms);
        });
    if (rc || (attributes[0] & 0xffffu) < 2) {
        IOLog("BALDUR Cpu: no performance protocol (%d)\n", rc);
        (void)thread_terminate(current_thread());
        return;
    }
    unsigned cpu, mhz = measuredMHz(&cpu);
    IOLog("BALDUR Cpu: SCMI %#x performance %#x domains=%u; cpu%u runs at %u MHz\n", base[0], perf[0], attributes[0] & 0xffffu, cpu, mhz);

    uint32_t top[2] = {}, ceiling[2] = {}, now[2] = {}, topKHz[2] = {};
    baldur_load::Heat heat;
    const int (&lastTemp)[2] = heat.last();
    uint64_t deadline = 0;
    for (uint32_t d = 0; d < 2; ++d) {
        const uint32_t (&a)[8] = levels[d];
        const int before = levelOf(d);
        if (described[d] || !a[3] || a[3] > 64) {
            IOLog("BALDUR Cpu: cluster %u has no usable levels (%u)\n", d, a[3]);
            continue;
        }
        topKHz[d] = a[2];
        top[d] = a[3];
        ceiling[d] = top[d] * gPercent / 100;
        now[d] = before > 0 ? uint32_t(before) : 1;
        IOLog("BALDUR Cpu: cluster %u flags=%#x level %d of %u (%u MHz), ceiling %u, %d.%d C\n", d, a[0], before, top[d], topKHz[d] / 1000,
              ceiling[d], hottest(d) / 10, hottest(d) % 10);
    }
    if (top[1]) findFast(1);
    if (gPercent < 2) {
        (void)thread_terminate(current_thread());
        return;
    }
    baldur_memory_start();
    baldur_load::Asking asking[2];
    uint32_t refusals = 0, moves = 0;
    bool rested = false;
    uint32_t set[2] = {now[0], now[1]};                  // now: what the temperature allows; set: what the cluster was given
    uint64_t turn = 0;                                   // ticks until the reports or the turns of baldur-cpu-ab
    gLoads.governed = gLoad == 2;
    for (unsigned tick = 0;; ++tick) {
        if (tick % 8 == 0 && iceland_battery_temp_deci) heat.battery(iceland_battery_temp_deci());
        const bool rest = resting();
        for (unsigned d = 0; d < 2; ++d) {
            if (!top[d]) continue;
            const int t = hottest(d);
            uint32_t want = heat.next(d, now[d], t, {top[d], ceiling[d], tick < 4, rested && !rest});
            if (const uint32_t cap = top[d] * kSaving[d] / 100; __atomic_load_n(&iceland_pm_lpm, __ATOMIC_RELAXED) && want > cap) want = cap;
            if (const uint32_t low = top[d] / 3 ? top[d] / 3 : 1; rest && want > low) want = low;
            now[d] = want;
            if (t > 0) gLoads.warm[d] += unsigned(t);
        }
        ++gLoads.begun;
        rested = rest;
        // The first 40 s belong to the start, which wants all there is.
        const uint32_t load = tick < 160 ? 0 : __atomic_load_n(&gLoad, __ATOMIC_RELAXED);
        if (gLoadAb && load == 2) {
            if (++turn >= 4 * gLoadAb) gLoads.report(top, lastTemp), gLoads.governed = !gLoads.governed, turn = 0;
        } else {
            gLoads.governed = load == 2;
            if (load && ++turn >= (gLoads.lines < 40 ? 240 : 2400)) gLoads.report(top, lastTemp), turn = 0;   // every minute for 40 minutes (the heat test), then every ten
        }
        if (load && tick % 20 == 7 && baldur_idle_power)
            if (const int power = baldur_idle_power()) gLoads.milliwatts += power, ++gLoads.powers;
        clock_interval_to_deadline(250, NSEC_PER_MSEC, &deadline);
        for (;;) {
            uint32_t want[2] = {now[0], now[1]}, wanted[2];
            const bool seen = load && gLoads.look(top, now, set, heat, !rest, wanted);
            bigCores(__atomic_load_n(&gNight, __ATOMIC_RELAXED) && load && gLoads.known, !rest, gLoads.crowd);
            if (seen || !load) {                         // without a look at the cores (the start, baldur-cpu-load=0) they count as busy
                constexpr uint32_t kAll[2] = {1000, 1000};
                const uint32_t mhz[2] = {baldur_load::kShape[0].mhz(set[0]), baldur_load::kShape[1].mhz(set[1])};
                baldur_memory_look(mhz, seen ? gLoads.most : kAll, !rest, seen && gLoads.fresh, seen && gLoads.moving,
                                   __atomic_load_n(&iceland_pm_lpm, __ATOMIC_RELAXED) || now[1] < top[1] / 2, __atomic_load_n(&gBoost, __ATOMIC_RELAXED) != 0,
                                   uint8_t(__atomic_load_n(&gFloors, __ATOMIC_RELAXED)), seen ? baldur_load::kChase[gLoads.step].rung : 0);
            }
            if (seen && gLoads.governed) want[0] = wanted[0], want[1] = wanted[1];
            else if (load && gLoads.known && gLoads.governed)                       // too soon after the last look: as it is, but never above what is allowed
                for (unsigned d = 0; d < 2; ++d) want[d] = set[d] < now[d] ? set[d] : now[d];
            baldur_load::askBoth(asking, top, now, want, set, milliseconds(), setLevel, [&](unsigned d, uint32_t level, bool taken, bool first, auto news) {
                if (taken) ++moves, ++gLoads.moves;
                else if (first && refusals++ < 5) IOLog("BALDUR Cpu: cluster %u refused level %u\n", d, level);
                if (news == baldur::Patience::News::Silent)
                    IOLog("BALDUR Cpu: cluster %u refused 20 levels in a row; asked seldom from now on, except to cool down\n", d);
                else if (news == baldur::Patience::News::Back) IOLog("BALDUR Cpu: cluster %u takes levels again\n", d);
            });
            if (resting() != rest) break;
            uint64_t next = deadline;
            if (load) {
                const bool calm = set[0] <= top[0] / 3 && set[1] <= top[1] / 3;
                clock_interval_to_deadline(baldur_load::lookMs(rest, calm && !gLoads.moving, gLoads.most[gLoads.most[1] > gLoads.most[0]]), NSEC_PER_MSEC, &next);
            }
            const bool last = next >= deadline;
            if (assert_wait_deadline(event_t(&gRest), THREAD_UNINT, last ? deadline : next) == THREAD_WAITING) (void)thread_block(THREAD_CONTINUE_NULL);
            if (last && mach_absolute_time() >= deadline) break;
        }
        if (tick % 80 == 2 && !rest && !__atomic_exchange_n(&gMeasuring, 1, __ATOMIC_ACQUIRE)) {
            thread_t thread = nullptr;
            if (kernel_thread_start(measureBig, nullptr, &thread) == KERN_SUCCESS) thread_deallocate(thread);
            else gMeasuring = 0;
        }
        if (tick == 4 || (tick % 80 == 4 && tick)) {   // 1 s after the start, then every 20 s
            mhz = measuredMHz(&cpu);
            IOLog("BALDUR Cpu: levels %d/%u %d/%u (asked %u) at %d.%d and %d.%d C, cpu%u runs at %u MHz, cpu6 at %u MHz, %u changes\n", levelOf(0),
                  top[0], levelOf(1), top[1], set[1], lastTemp[0] / 10, lastTemp[0] % 10, lastTemp[1] / 10, lastTemp[1] % 10, cpu, mhz,
                  __atomic_load_n(&gMeasured, __ATOMIC_RELAXED), moves);
        }
    }
}

}  // namespace

// The hottest sensor of a cluster (0: cpu0 to cpu5, 1: cpu6 and cpu7), for BaldurHeat.cpp. Reads the chip.
extern "C" int32_t baldur_cpu_temp_deci(uint32_t cluster) { return cluster < 2 ? hottest(cluster) : kNoTemp; }

int32_t iceland_soc_max_temp_deci(void)
{
    const int a = hottest(0), b = hottest(1);
    return a > b ? a : b;
}

void baldur_cpu_rest(bool on)
{
    __atomic_store_n(&gRest, on ? 1u : 0u, __ATOMIC_RELEASE);
    (void)thread_wakeup(event_t(&gRest));
}

void baldur_cpu_touched(void)
{
    if (__atomic_load_n(&gLoad, __ATOMIC_RELAXED) == 2) (void)thread_wakeup(event_t(&gRest));
}

void baldur_cpu_moved(void)
{
    (void)__atomic_add_fetch(&gMoved, 1, __ATOMIC_RELAXED);
    if (__atomic_load_n(&gLoad, __ATOMIC_RELAXED) == 2 && __atomic_load_n(&gBoost, __ATOMIC_RELAXED)) (void)thread_wakeup(event_t(&gRest));
}

bool baldur_load_follows(void) { return !gLoadAb || gLoads.governed; }

void baldur_cpufreq_start(void)
{
    (void)PE_parse_boot_argn("baldur-cpu", &gPercent, sizeof(gPercent));
    if (!gPercent) return;
    if (gPercent > 100) gPercent = 100;
    uint32_t load = 0;
    (void)PE_parse_boot_argn("baldur-cpu-load", &load, sizeof(load));
    (void)PE_parse_boot_argn("baldur-cpu-ab", &gLoadAb, sizeof(gLoadAb));
    uint32_t boost = 0;
    (void)PE_parse_boot_argn("baldur-cpu-boost", &boost, sizeof(boost));
    gBoost = boost ? 1 : 0;
    gDrawOid.oid_parent = &sysctl__debug_children;
    gDrawOid.oid_number = OID_AUTO;
    gDrawOid.oid_kind = CTLTYPE_INT | CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_OID2;
    gDrawOid.oid_name = "baldur_draw";
    gDrawOid.oid_handler = drawSysctl;
    gDrawOid.oid_fmt = "I";
    gDrawOid.oid_descr = "BaldurCpuFreq: milliwatts the tablet takes";
    gDrawOid.oid_version = SYSCTL_OID_VERSION;
    sysctl_register_oid(&gDrawOid);
    baldur_switch::publish(gBoostOid, "baldur_cpu_boost", boostSysctl, "BaldurCpuFreq: 1 the highest clocks allowed while a finger or pictures are there", baldur_switch::Who::Screen);
    uint32_t floors = 0;
    (void)PE_parse_boot_argn("baldur-cpu-floors", &floors, sizeof(floors));
    gFloors = floors > 2 ? 2 : floors;
    baldur_switch::publish(gFloorsOid, "baldur_cpu_floors", floorsSysctl, "BaldurCpuFreq: the clocks kept however little there is to do: 0 as always, 1 lower, 2 hardly any",
                           baldur_switch::Who::Screen);
    uint32_t chase = 0;
    (void)PE_parse_boot_argn("baldur-cpu-chase", &chase, sizeof(chase));
    gChase = chase > 1 + baldur_load::kChaseTop ? 0 : chase;
    baldur_switch::publish(gChaseOid, "baldur_cpu_chase", chaseSysctl, "BaldurCpuFreq: 1 higher clocks for as long as they make more pictures, 2 to 6 always that step",
                           baldur_switch::Who::Screen);
    baldur_switch::publishText(gPicturesOid, "baldur_cpu_pictures", picturesSysctl, "BaldurCpuFreq: what debug.baldur_cpu_chase does");
    uint32_t night = 0;
    (void)PE_parse_boot_argn("baldur-cpu-night", &night, sizeof(night));
    gNight = night ? 1 : 0;
    baldur_switch::publish(gNightOid, "baldur_cpu_night", nightSysctl, "BaldurCpuFreq: 1 the two big cores rest while no display is lit", baldur_switch::Who::Screen);
    uint32_t background = 0;
    (void)PE_parse_boot_argn("baldur-cpu-background", &background, sizeof(background));
    gBackground = background ? 1 : 0;
    baldur_switch::publish(gBackgroundOid, "baldur_cpu_background", backgroundSysctl, "BaldurCpuFreq: 1 work nobody waits for does not raise the clocks", baldur_switch::Who::Screen);
    baldur_switch::publishText(gBackgroundMsOid, "baldur_cpu_background_ms", backgroundMsSysctl, "BaldurCpuFreq: milliseconds of background work on each core since the start");
    gLoad = load > 2 ? 2 : load;
    if (gLoadAb && gLoadAb < 10) gLoadAb = 10;
    baldur_switch::publish(gLoadOid, "baldur_cpu_load", loadSysctl, "BaldurCpuFreq: 0 the highest clock the temperature allows, 1 the same and count, 2 as much as the work needs",
                           baldur_switch::Who::Screen);
    thread_t thread = nullptr;
    if (kernel_thread_start(worker, nullptr, &thread) == KERN_SUCCESS) thread_deallocate(thread);
}
