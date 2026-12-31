// SPDX-License-Identifier: BSD-2-Clause-Patent
// baldur-video-watch=1, debug.baldur_video_watch (off): a second pair of eyes for backlog item 47. About once in fifty power-ups the decoder stops answering 2 ms
// after the first piece of film: the core that reads its status waits for good, the rest of the chip works on for up to seven seconds, while the DSP, the
// battery's processor and the Wi-Fi chip's interrupts fall silent one after the other (log 38). Meanwhile other cores can still look. Two threads, each held on
// one core, notice a wait of 3 ms at the decoder, and again at 20 and at 100. First the log gets who waits for which register, then each thread reads its
// registers, group by group, a line of the log for each: the clocks and the decoder on one core, the address translation on the other, because either may
// hang whoever asks it. The trail (BaldurQcom/Trail.h) has them one by one, for a panic. The first times that film runs well they look too, for
// comparison ("watch: 0 ms"). They read only.
#include <IOKit/IODeviceMemory.h>
#include <IOKit/IOLib.h>
#include <kern/thread.h>
#include "PlainIo.h"
#include "Trail.h"
#include "VideoHw.h"
#include "VideoSmmu.h"
#include "VideoSwitch.h"

extern "C" processor_t cpu_to_processor(int cpu);
extern "C" processor_t thread_bind(processor_t processor);
extern volatile int32_t baldur_video_stage;                        // BaldurVideo.cpp

namespace {
using namespace sm8750video;

struct Look { const char *name; uint64_t pa; };
enum { kClocks, kTranslation, kOwnClocks, kDecoder, kPorts, kGroups };
constexpr uint64_t kCc = sm8850::kVideoCc, kCore = sm8850::kIris, kPort = 0x17d1000;       // kPort: sf_qtb, the decoder's way into the address translation
constexpr uint64_t kBank = 1ull << 40;                           // an offset in the decoder's own bank of the address translation: known only when it has one
constexpr uint32_t kOpen = 0xc10;                                // requests a port has let in and not answered yet (Linux: QTB_NS_DBG_PORT_N_OT_SNAPSHOT)
constexpr Look kChip[] = {                                       // the chip's clock controller: the branches that lead to the decoder
    {"watch gcc ahb", kGcc + sm8850::kGccVideoAhb},     {"watch gcc axi0", kGcc + sm8850::kGccVideoAxi0},
    {"watch gcc axi1", kGcc + sm8850::kGccVideoAxi1},   {"watch gcc xo", kGcc + sm8850::kGccVideoXo},
    {"watch gcc bcr", kGcc + 0x32000}};
constexpr Look kSmmuLooks[] = {                                  // the ports, a flush in progress, faults of the whole and of the decoder's bank
    {"watch port open", kPort + kOpen},                 {"watch smmu tlb", kSmmu + 0x74},
    {"watch smmu gfsr", kSmmu + 0x48},                  {"watch bank tlb", kBank + vsmmu::kTlbStatus},
    {"watch bank fsr", kBank + vsmmu::kFsr},            {"watch bank far", kBank + vsmmu::kFarLo},
    {"watch bank fsynr", kBank + vsmmu::kFsynr0},       {"watch bank sctlr", kBank + vsmmu::kSctlr}};
constexpr Look kController[] = {                                 // the decoder's own clock controller
    {"watch ahb clk", kCc + sm8850::kCcAhbClk},         {"watch pll0", kCc + sm8850::kCcPll0},
    {"watch pll1", kCc + sm8850::kCcPll1},              {"watch pll2", kCc + sm8850::kCcPll2},
    {"watch mvs0c gdsc", kCc + sm8850::kCcMvs0cGdsc},   {"watch mvs0c cfg", kCc + sm8850::kCcMvs0cGdsc + 4},
    {"watch mvs0c clk", kCc + sm8850::kCcMvs0cClk},     {"watch mvs0c free", kCc + sm8850::kCcMvs0cFreerun},
    {"watch mvs0c rcg", kCc + sm8850::kCcMvs0cRcg},     {"watch mvs0 gdsc", kCc + sm8850::kCcMvs0Gdsc},
    {"watch mvs0 cfg", kCc + sm8850::kCcMvs0Gdsc + 4},  {"watch mvs0 clk", kCc + sm8850::kCcMvs0Clk},
    {"watch mvs0 free", kCc + sm8850::kCcMvs0Freerun},  {"watch mvs0 rcg", kCc + sm8850::kCcMvs0Rcg},
    {"watch vpp0 gdsc", kCc + sm8850::kCcVpp0Gdsc},     {"watch vpp1 gdsc", kCc + sm8850::kCcVpp1Gdsc}};
constexpr Look kOwn[] = {                                        // the decoder itself: its always-on part, the firmware's side, the wrapper
    {"watch aon lpi", kCore + kAonVideoCtlNocLpiStatus}, {"watch ctrl status", kCore + kCtrlStatus},
    {"watch core power", kCore + kCorePowerStatus}};
constexpr Look kOthers[] = {                                     // the ports of the two system networks and of the Wi-Fi chip (anoc_1_qtb, anoc_2_qtb, pcie_qtb); a port
    {"watch system1 open", 0x16f2000 + kOpen},          {"watch system2 open", 0x171e000 + kOpen},            // without its clock hangs whoever asks:
    {"watch pcie open", 0x16cd000 + kOpen},             {"watch pcie open 2", 0x16cd000 + kOpen + 0x10}};     // only when all is lost anyway
constexpr struct { const char *name; const Look *looks; unsigned count; } kGroup[kGroups] = {
    {"clocks", kChip, sizeof kChip / sizeof(Look)}, {"translation", kSmmuLooks, sizeof kSmmuLooks / sizeof(Look)},
    {"own clocks", kController, sizeof kController / sizeof(Look)}, {"decoder", kOwn, sizeof kOwn / sizeof(Look)},
    {"other ports", kOthers, sizeof kOthers / sizeof(Look)}};
constexpr unsigned kMost = 16;
constexpr struct { int core; uint32_t groups; } kThread[] = {{5, 1u << kClocks | 1u << kOwnClocks | 1u << kDecoder}, {4, 1u << kTranslation | 1u << kPorts}};
constexpr unsigned kThreads = sizeof kThread / sizeof kThread[0];
constexpr uint64_t kStuckMs[] = {3, 20, 100};
constexpr unsigned kStages = sizeof kStuckMs / sizeof kStuckMs[0];
constexpr uint64_t kStaleMs = 2000;                              // longer than that nobody waits here: a mark that was left behind
constexpr unsigned kNormal = 3;                                  // so many looks in good times, for comparison
constexpr int kFilmRuns = 0x42;

uintptr_t gVa[kGroups][kMost];
volatile uint32_t gOn, gStarted;

uintptr_t window(uint64_t pa)
{
    IODeviceMemory *m = IODeviceMemory::withRange(pa & ~0xfffull, 0x1000);
    IOMemoryMap *map = m ? m->map(kIOMapAnywhere | kIOMapInhibitCache) : nullptr;         // kept: the thread lives as long as the kernel
    if (m) m->release();
    return map ? uintptr_t(map->getVirtualAddress()) + uintptr_t(pa & 0xfff) : 0;
}

// The decoder gets its bank of the address translation at its first start and keeps it: 0 until then.
uint64_t place(uint64_t pa) { return pa & kBank ? baldur_video_bank() ? kSmmu + baldur_video_bank() + (pa & 0xfff) : 0 : pa; }

void look(unsigned me, uint64_t waited)
{
    static char lines[kThreads][700];
    char *const line = lines[me];
    if (!me) {
        uint32_t queue[12];
        const unsigned words = baldur_video_queues(queue, sizeof queue / sizeof queue[0]);
        size_t n = 0;
        line[0] = 0;
        baldur_trail("watch: the decoder does not answer, ms", waited, 0);
        for (unsigned i = 0; i + 1 < words; i += 2) {
            baldur_trail(i < 6 ? "watch queue read, written" : "watch firmware says", queue[i], queue[i + 1]);
            n += size_t(snprintf(line + n, sizeof lines[me] - n, " %x/%x", queue[i], queue[i + 1]));
        }
        IOLog("BALDUR Video: watch: %llu ms without an answer; queues%s\n", waited, line);
        uint64_t now, hz;
        __asm__ volatile("mrs %0, cntvct_el0\n mrs %1, cntfrq_el0" : "=r"(now), "=r"(hz));
        line[baldur_trail_registers(now, hz, line, sizeof lines[me] - 1)] = 0;
        if (waited) IOLog("BALDUR Video: watch: %s\n", line);
    }
    for (unsigned g = 0; g < kGroups; ++g) {
        if (!(kThread[me].groups >> g & 1) || (g == kPorts && !waited)) continue;
        size_t n = 0;
        for (unsigned i = 0; i < kGroup[g].count; ++i) {
            const Look &l = kGroup[g].looks[i];
            const uint64_t pa = place(l.pa);
            if (!pa || (!gVa[g][i] && !(gVa[g][i] = window(pa)))) continue;
            uint32_t v;
            baldur_register *const mark = baldur_register_in("watch", pa);
            v = baldur_io::load32(gVa[g][i]);
            __asm__ volatile("dsb sy" ::: "memory");
            baldur_register_out(mark, pa);
            baldur_trail(l.name, v, 0);
            if (n + 40 < sizeof lines[me]) n += size_t(snprintf(line + n, sizeof lines[me] - n, "%s%s %x", n ? ", " : "", l.name + 6, v));
        }
        IOLog("BALDUR Video: watch: %llu ms, %s: %s\n", waited, kGroup[g].name, line);
    }
}

void watch(void *index, wait_result_t)
{
    const unsigned me = unsigned(uintptr_t(index));
    thread_set_thread_name(current_thread(), "baldur-video-watch");
    (void)thread_bind(cpu_to_processor(kThread[me].core));
    IOSleep(1);                                                  // the binding holds from the next run on
    IOLog("BALDUR Video: watch: looks on while the decoder starts, held on core %d\n", kThread[me].core);
    unsigned stage = 0, normal = 0;
    for (;; IOSleep(__atomic_load_n(&gOn, __ATOMIC_RELAXED) ? 1 : 500)) {
        if (!__atomic_load_n(&gOn, __ATOMIC_RELAXED) || !baldur_video_bank()) continue;
        const uint64_t waited = baldur_register_wait("video", kStuckMs[0], kStaleMs);
        if (!waited) stage = 0;
        else if (stage < kStages && waited >= kStuckMs[stage]) ++stage, look(me, waited);
        if (!waited && normal < kNormal && baldur_video_stage == kFilmRuns) ++normal, look(me, 0), IOSleep(200);
    }
}
}  // namespace

extern "C" void baldur_video_watch(uint32_t on)
{
    __atomic_store_n(&gOn, on, __ATOMIC_RELAXED);
    if (!on || __atomic_exchange_n(&gStarted, 1u, __ATOMIC_ACQ_REL)) return;
    for (unsigned i = 0; i < kThreads; ++i) {
        thread_t t = nullptr;
        if (kernel_thread_start(watch, reinterpret_cast<void *>(uintptr_t(i)), &t) == KERN_SUCCESS) thread_deallocate(t);
    }
}
