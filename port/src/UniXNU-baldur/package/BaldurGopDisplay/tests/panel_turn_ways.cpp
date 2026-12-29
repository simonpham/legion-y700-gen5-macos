// SPDX-License-Identifier: BSD-2-Clause-Patent
// PanelTurn.cpp itself, with threads, a panel of three buffers and a GPU made up for it: whatever way a picture takes, and whatever the GPU does
// wrong, the buffer that is handed to the panel holds the picture. Compressed pictures lie scrambled in memory: only the made-up GPU knows how to read
// them, so a processor that looks at one directly brings rubbish to the panel. Every scenario runs in a process of its own.
//   xcrun clang++ -std=c++20 -O2 -Wall -Wextra -Ipackage/BaldurGopDisplay/tests/stub package/BaldurGopDisplay/tests/panel_turn_ways.cpp -o /tmp/ways && /tmp/ways
#include <algorithm>
#include <sys/wait.h>
#include <unistd.h>
#include <atomic>
#include <condition_variable>
#include <cstdarg>
#include <cstring>
#include <map>
#include <mutex>
#include <random>
#include <string>
#include <thread>
#include <vector>
#include "../PanelTurn.cpp"
#include "../PanelScan.h"
extern "C" void baldur_lab_film(const void *, uint64_t, uint32_t, uint32_t) {}     // the recorder, not under test

#define CHECK(ok) do { if (!(ok)) { printf("  FAILED line %d: %s\n", __LINE__, #ok); fflush(stdout); _exit(1); } } while (0)

static std::map<std::string, uint32_t> gArguments;
static std::mutex gLogLock;
static std::string gLog;
extern "C" int PE_parse_boot_argn(const char *name, void *out, int)
{
    const auto at = gArguments.find(name);
    if (at != gArguments.end()) memcpy(out, &at->second, 4);
    return at != gArguments.end();
}
extern "C" void testLog(const char *format, ...)
{
    char line[600];
    va_list a;
    va_start(a, format);
    vsnprintf(line, sizeof line, format, a);
    va_end(a);
    const std::lock_guard<std::mutex> hold(gLogLock);
    gLog += line;
}
static bool said(const char *what) { const std::lock_guard<std::mutex> hold(gLogLock); return gLog.find(what) != std::string::npos; }
extern "C" void flush_dcache64(uint64_t, unsigned, int) {}
extern "C" unsigned native_legacy_refresh_hz(void) { return 165; }
extern "C" bool baldur_screen_lit(void) { return true; }
static uint32_t gPaced, gPacedApart;
extern "C" void baldur_pace_picture(uint64_t swapped, uint64_t shown, bool apart) { CHECK(shown >= swapped); ++gPaced, gPacedApart += apart; }

// ---- the display's work loop, as far as baldur-turn-async needs it: what ends a picture waits for whoever is on it ----
static std::mutex gLoop;
static std::condition_variable gLoopFree;
static OSObject gDisplay, gFrom, gTo;
static const void *gEndedRequest;
static bool gEndedDrawn;
static void ended(OSObject *display, const void *request, bool drawn)
{
    const std::lock_guard<std::mutex> hold(gLoop);
    CHECK(display == &gDisplay && request && !gEndedRequest && gDisplay.held == 2 && gFrom.held == 2 && gTo.held == 2);
    gEndedRequest = request, gEndedDrawn = drawn;
    gLoopFree.notify_all();
}

// ---- the panel ----
constexpr uint32_t kW = 640, kH = 400, kStride = kH * 4;            // of the picture; the panel's lines are exactly as long as it is high
static uint8_t *gBuffers[3];
static baldur_panel::Rotation gRotation;
static uint32_t gDrawingInto = 3, gHandedOver = 3, gBegun, gEnded;
static std::atomic<bool> gFlipping{true};
static uint64_t gHandedAt;
static bool takenNow() { return mach_absolute_time() - gHandedAt > 2000000; }
extern "C" void *baldur_scan_begin(void)
{
    if (!gFlipping) return nullptr;
    do gRotation.settle(takenNow()); while (gRotation.full() && !usleep(200));
    gDrawingInto = gRotation.spare();
    CHECK(gDrawingInto != gRotation.held);
    ++gBegun;
    return gBuffers[gDrawingInto];
}
extern "C" void baldur_scan_end(bool drawn)
{
    if (!gFlipping || gDrawingInto == 3) return;
    const uint32_t b = gDrawingInto;
    gDrawingInto = 3;
    ++gEnded;
    if (!drawn) return;
    gRotation.hand(b, takenNow());
    gHandedOver = b, gHandedAt = mach_absolute_time();
}
extern "C" void baldur_scan_hold(bool on)
{
    CHECK(on ? gDrawingInto != 3 : gRotation.held != 3);
    gRotation.held = on ? gDrawingInto : 3;
    if (on) gDrawingInto = 3;
}
extern "C" uint32_t baldur_scan_address(void) { return gFlipping && gDrawingInto != 3 ? 0xba000000u + (gDrawingInto << 25) : 0; }
extern "C" const volatile void *baldur_scan_picture(void) { return gHandedOver == 3 ? gBuffers[0] : gBuffers[gHandedOver]; }
extern "C" void baldur_scan_wait(void) { while (!takenNow()) usleep(100); }

// ---- the GPU: one job at a time, after the picture's own ----
enum Kind {Good, Late, Lost, Losing, Wrong, Reversed, Refuses, Busy, LateOnce, Gone, Stuck};
static Kind gKind;
static std::mutex gGpuLock;
static struct {bool active, lost, compressed; baldur_turn::Job job; uint64_t end;} gGpuJob;
static uint32_t gGpuJobs, gPlains;
constexpr uint32_t kSecret = 0x5a3c96f1;
static std::vector<uint32_t> unscrambled(const uint8_t *from)
{
    std::vector<uint32_t> rows(kW * kH);
    memcpy(rows.data(), from, kW * kH * 4);
    for (uint32_t &p : rows) p ^= kSecret;
    return rows;
}
static std::atomic<uint64_t> gDrawnAt{0};                           // when the picture itself is complete
static std::thread *gGpuThread;
static void gpuThread()
{
    for (;;) {
        usleep(50);
        const std::lock_guard<std::mutex> hold(gGpuLock);
        if (!gGpuJob.active || gGpuJob.lost || mach_absolute_time() < gGpuJob.end || mach_absolute_time() < gDrawnAt) continue;
        std::vector<uint32_t> rows;
        if (gGpuJob.compressed) rows = unscrambled(gGpuJob.job.picture), gGpuJob.job.picture = reinterpret_cast<const uint8_t *>(rows.data());
        for (uint32_t b = 0; b < baldur_turn::bands(gGpuJob.job); ++b) baldur_turn::band(gGpuJob.job, b);
        if (gKind == Wrong && gGpuJobs > 5) memset(gGpuJob.job.panel + kStride * 100, 0x55, kStride * 200);
        gGpuJob.active = false;
    }
}
extern "C" int baldur_gputurn_submit(uint32_t display, void *memory, const baldur_packed::Picture *laid, uint32_t w, uint32_t h, uint32_t turn, uint64_t panel, uint32_t panelStride, uint32_t)
{
    static uint32_t asked;
    ++asked;
    CHECK(!display && panelStride == kStride && w == kW && h == kH && (turn == 90 || turn == 270) && laid->stride == kW * 4);
    if (gKind == Refuses || gKind == Gone) return -1;
    if (gKind == Busy && asked % 3) return 1;
    const std::lock_guard<std::mutex> hold(gGpuLock);
    CHECK(!gGpuJob.active);
    ++gGpuJobs;
    const uint64_t late = gKind == Stuck ? 2100000000 : gKind == Late || (gKind == LateOnce && gGpuJobs == 20) ? 30000000 : 300000;
    gGpuJob = {true, (gKind == Lost && gGpuJobs == 9) || (gKind == Losing && gGpuJobs > 8), laid->compressed, {static_cast<uint8_t *>(memory) + laid->pixels, laid->stride, gBuffers[(panel - 0xba000000u) >> 25], panelStride, w, h,
               gKind == Reversed ? 360 - turn : turn, false}, mach_absolute_time() + late};
    return 0;
}
extern "C" int baldur_gputurn_state(uint32_t, uint32_t *a, uint32_t *b)
{
    const std::lock_guard<std::mutex> hold(gGpuLock);
    if (a) *a = 400;
    if (b) *b = 600;
    if (gGpuJob.active && gGpuJob.lost) return gGpuJob.active = false, -1;
    return !gGpuJob.active;
}
extern "C" int baldur_gputurn_wait(uint32_t, uint32_t us)
{
    const uint64_t end = mach_absolute_time() + us * 1000ull;
    for (;;) {
        const int s = baldur_gputurn_state(0, nullptr, nullptr);
        if (s || mach_absolute_time() > end) return s;
        usleep(100);
    }
}

extern "C" const void *baldur_gputurn_plain(uint32_t display, void *memory, const baldur_packed::Picture *laid, uint32_t w, uint32_t h, uint32_t *stride)
{
    static std::vector<uint32_t> rows;
    CHECK(!display && laid->compressed && w == kW && h == kH && !gByGpu.late);
    if (gKind == Gone || !baldur_gputurn_wait(0, 4000000)) return nullptr;
    while (mach_absolute_time() < gDrawnAt) usleep(50);
    ++gPlains;
    std::vector<uint32_t>(kW * kH, 0x77777777).swap(rows);          // whoever still holds the last ones sees that they are gone
    rows = unscrambled(static_cast<const uint8_t *>(memory) + laid->pixels);
    *stride = kW * 4;
    return rows.data();
}

// ---- macOS ----
enum Kept {Rows, Packed, Both};                                     // what the surfaces hold: plain rows, compressed pictures, or now this and now that
static Kept gKept;
constexpr baldur_packed::Picture kRows = {false, 4, kW * 4, 0, 0, 0, kW * kH * 4}, kPacked = {true, 4, kW * 4, 8192, 64, 0x801, 8192 + kW * kH * 4};
struct World {
    std::mt19937 rng{7};
    std::vector<uint32_t> surface[3];
    std::vector<uint8_t> packed[3];
    uint32_t swap = 0;
    World()
    {
        for (auto &b : gBuffers) b = static_cast<uint8_t *>(IOMallocAligned(kStride * kW, 4096)), memset(b, 0x11, kStride * kW);
        for (auto &s : surface) { s.resize(kW * kH); for (uint32_t &p : s) p = rng(); }
        for (auto &m : packed) m.resize(kPacked.bytes);
        gGpuThread = new std::thread(gpuThread);
    }
    void paint(std::vector<uint32_t> &s)
    {
        // After the picture before, or as it was two pictures ago: what blinks comes back to what some buffer still holds.
        const auto &before = surface[(&s - surface + (rng() % 3 ? 2 : 1)) % 3];
        std::copy(before.begin(), before.end(), s.begin());         // in place: a late GPU may still read it, and the driver keeps the memory for it
        const uint32_t n = rng() % 20 == 0 ? kW * kH : rng() % 4000, at = rng() % (kW * kH);
        for (uint32_t i = 0; i < n; ++i) s[(at + i) % (kW * kH)] = n == kW * kH ? rng() : 0xff00ff00 + swap;
    }
    // The buffer handed over last holds this picture under the turn that is in force; the other thread is kept out meanwhile.
    void check(const std::vector<uint32_t> &s, bool same = true)
    {
        IOLockLock(gFrame);
        static std::vector<uint8_t> want(kStride * kW);
        const baldur_turn::Job job = {reinterpret_cast<const uint8_t *>(s.data()), kW * 4, want.data(), kStride, kW, kH, baldur_panel_turn(), false};
        for (uint32_t b = 0; b < baldur_turn::bands(job); ++b) baldur_turn::band(job, b);
        const uint8_t *shown = gFlipping ? gBuffers[gHandedOver] : gBuffers[0];
        CHECK(!memcmp(shown, want.data(), want.size()) == same);
        CHECK(gDrawingInto == 3 || gByGpu.pending);
        IOLockUnlock(gFrame);
    }
    // One swap, as NativeLegacyDisplay.cpp's kickOnce() goes about it. abandon: macOS takes it back while the GPU draws. canvas: the processors draw it
    // first. unread: nobody can read it, the swap ends with the last picture on the panel.
    void frame(bool abandon = false, bool canvas = false, bool unread = false)
    {
        auto &s = surface[swap % 3];
        paint(s);
        const bool scrambled = gKept == Packed || (gKept == Both && swap % 5 < 2);
        std::vector<uint8_t> &memory = packed[swap % 3];
        if (scrambled) for (uint32_t i = 0; i < kW * kH; ++i) reinterpret_cast<uint32_t *>(memory.data() + kPacked.pixels)[i] = s[i] ^ kSecret;
        void *const from = scrambled ? static_cast<void *>(memory.data()) : s.data();
        const baldur_packed::Picture &laid = scrambled ? kPacked : kRows;
        ++swap;
        const uint64_t swapped = mach_absolute_time();
        gDrawnAt = swapped + 200000;
        const void *request = &surface[swap % 2];                  // requests come back at the same address
        if (!canvas) for (int i = 0; i < 3; ++i) baldur_panel_turn_ahead(request, swapped, from, &laid, kW, kH, true, false);
        if (abandon) return;
        while (mach_absolute_time() < gDrawnAt) usleep(50);
        const void *rows = scrambled ? nullptr : s.data();
        if (scrambled && canvas) {
            uint32_t stride = 0;
            rows = baldur_panel_plain(from, &laid, kW, kH, &stride);
            CHECK(!rows == unread);
            if (!rows) return;
            CHECK(stride == kW * 4 && !memcmp(rows, s.data(), kW * kH * 4));
        }
        std::unique_lock<std::mutex> loop(gLoop);
        gEndedRequest = nullptr;
        while (gFrom.held != 1 || gTo.held != 1 || gDisplay.held != 1) loop.unlock(), usleep(10), loop.lock();       // of the picture before
        const auto later = [&] {
            return baldur_panel_turn_later(ended, &gDisplay, request, &gTo, gBuffers[0], kStride * kW, kStride, &gFrom, rows, kW * kH * 4, kW * 4, kW, kH);
        };
        IOLock *const drawing = gFrame;                             // held: the first cannot be drawn, and its thread be free again, before the second is offered
        if (drawing) IOLockLock(drawing);
        const bool taken = !canvas && later(), two = drawing && taken && gAsync != 2 && later();
        if (drawing) IOLockUnlock(drawing);
        CHECK(!two);
        if (taken) {
            gLoopFree.wait(loop, [] { return gEndedRequest != nullptr; });
            CHECK(gEndedRequest == request && gEndedDrawn);
        } else {
            CHECK(baldur_panel_turn_copy(gBuffers[0], kStride * kW, kStride, rows, kW * kH * 4, kW * 4, kW, kH, !canvas));
        }
        check(s, !unread);
    }
};

struct Scenario {
    const char *name;
    std::map<std::string, uint32_t> arguments;
    Kind kind;
    void (*run)(World &);
    Kept kept = Rows;
};
static void many(World &w) { for (int i = 0; i < 400; ++i) w.frame(i % 37 == 5, i % 41 == 7); }
static void turning(World &w)
{
    std::atomic<bool> stop{false};
    std::thread other([&] { for (uint32_t i = 0; !stop; ++i) usleep(30000), baldur_panel_turn_request(0, false), i % 3 == 0 ? IOLockLock(gFrame), gTiles.forget(), IOLockUnlock(gFrame) : void(); });
    many(w);
    stop = true;
    other.join();
    CHECK(said("turned by 270") && said("turned by 90"));
}
// macOS switches the display off: a picture without a surface. Black goes to the panel the way every picture does; the one of the desktop must not
// stay there, nor come back when the GPU ends late what it was given before. Afterwards the next picture is right again.
static void dark(World &w)
{
    for (int i = 0; i < 60; ++i) {
        for (int k = 0; k < 1 + i % 5; ++k) w.frame();
        if (i % 3 == 1) w.frame(true);                              // the GPU has one that macOS has taken back
        CHECK(baldur_panel_black(gBuffers[0], kStride * kW));
        CHECK(gDrawingInto == 3 && !gByGpu.pending);
        for (int look = 0; look < 2; ++look) {
            const auto *shown = reinterpret_cast<const uint32_t *>(gFlipping ? gBuffers[gHandedOver] : gBuffers[0]);
            for (uint32_t at = 0; at < kStride * kW / 4; ++at) CHECK(shown[at] == 0xff000000u);
            usleep(i % 10 ? 500 : 40000);                           // time for a late GPU
        }
        w.frame();
    }
    CHECK(said("black after"));
}
static const Scenario kScenarios[] = {
    {"as today", {}, Good, [](World &w) { many(w); CHECK(!gGpuJobs && !gKnown && !gCount.compared); }},
    {"turned over while drawing", {}, Good, turning},
    {"a thread of its own", {{"baldur-turn-async", 1}}, Good, [](World &w) { many(w); CHECK(gPacedApart > 370 && gPaced > gPacedApart && !gGpuJobs); }},
    {"a thread of its own, turned over", {{"baldur-turn-async", 1}}, Good, [](World &w) { turning(w); CHECK(gPacedApart > 370); }},
    {"a thread of its own, now and then", {{"baldur-turn-async", 2}}, Good, [](World &w) { many(w), many(w); CHECK(gPacedApart == 512); }},
    {"a thread of its own, changed tiles", {{"baldur-turn-async", 1}, {"baldur-turn-diff", 1}}, Good, [](World &w) { turning(w); CHECK(!gWrong && gCount.compared); }},
    {"a thread of its own, GPU ahead", {{"baldur-turn-async", 1}, {"baldur-gpu-turn", 2}}, Good, [](World &w) { turning(w); CHECK(gGpuPictures > 200 && !gGpuOff); }},
    {"changed tiles", {{"baldur-turn-diff", 1}}, Good, [](World &w) { many(w); CHECK(!gWrong && gCount.compared > 20000 && gCount.written < gCount.compared); }},
    {"changed tiles, turned over", {{"baldur-turn-diff", 1}}, Good, [](World &w) { turning(w); CHECK(!gWrong); }},
    {"changed tiles, one buffer", {{"baldur-turn-diff", 1}}, Good, [](World &w) { gFlipping = false; many(w); CHECK(!gCount.compared); }},
    {"changed tiles, somebody else draws", {{"baldur-turn-diff", 1}}, Good, [](World &w) {
        for (int i = 0; i < 30; ++i) w.frame();
        gTiles.rest = 0;
        for (int i = 0; i < 4; ++i) w.frame();
        for (int i = 0; i < 9 && gCompare; ++i) {
            for (int k = 0; k < 6; ++k) gTiles.rest = 0, w.frame();
            for (auto &b : gBuffers) memset(b, 0, kStride * kW);
            gTiles.rest = 0;
            w.frame();
        }
        CHECK(said("changed by itself")); }},
    {"GPU, waited for", {{"baldur-gpu-turn", 1}}, Good, [](World &w) { many(w); CHECK(gGpuPictures > 300 && !gGpuOff && !gGpuLate); }},
    {"GPU ahead", {{"baldur-gpu-turn", 2}}, Good, [](World &w) { many(w); CHECK(gGpuPictures > 300 && !gGpuOff && !gGpuLate); }},
    {"GPU ahead, turned over", {{"baldur-gpu-turn", 6}}, Good, [](World &w) { turning(w); CHECK(gGpuPictures > 200 && !gGpuOff); }},
    {"GPU and changed tiles", {{"baldur-gpu-turn", 2}, {"baldur-turn-diff", 1}}, Busy, [](World &w) { turning(w); CHECK(gGpuPictures > 60 && gCount.busy > 60 && gCount.compared && !gWrong); }},
    {"GPU always late", {{"baldur-gpu-turn", 1}}, Late, [](World &w) { many(w); CHECK(gGpuOff && gGpuLate == 3 && said("third picture within a minute")); }},
    {"GPU ahead, late once", {{"baldur-gpu-turn", 2}}, LateOnce, [](World &w) { for (int i = 0; i < 200; ++i) w.frame(); CHECK(!gGpuOff && gGpuLate == 1 && gGpuPictures > 150); }},
    {"GPU loses one", {{"baldur-gpu-turn", 2}}, Lost, [](World &w) { many(w); CHECK(!gGpuOff && gGpuLost == 1 && gGpuPictures > 300 && said("lost a picture")); }},
    {"GPU loses many", {{"baldur-gpu-turn", 2}}, Losing, [](World &w) { many(w); CHECK(gGpuOff && gGpuLost == 3 && gGpuJobs == 11 && said("third picture within a minute")); }},
    {"GPU loses one now and then", {{"baldur-gpu-turn", 2}}, Good, [](World &) {
        uint64_t minute;
        nanoseconds_to_absolutetime(61000000000ull, &minute);
        for (int i = 0; i < 9; ++i) {
            gpuTrouble("the GPU lost a picture");
            CHECK(!gGpuOff);
            for (uint64_t &at : gGpuTrouble) if (at) at -= at > minute ? minute : at - 1;
        }
    }},
    {"GPU draws rubbish", {{"baldur-gpu-turn", 2}}, Wrong, [](World &w) { many(w); CHECK(gGpuOff && gGpuJobs == 6 && said("wrongly")); }},
    {"GPU turns the other way", {{"baldur-gpu-turn", 2}}, Reversed, [](World &w) { many(w); CHECK(!gGpuOff && gGpuOther && gGpuPictures > 300); }},
    {"GPU refuses", {{"baldur-gpu-turn", 1}}, Refuses, [](World &w) { many(w); CHECK(gGpuOff && !gGpuJobs); }},
    {"dark", {}, Good, dark},
    {"dark, one buffer", {}, Good, [](World &w) { gFlipping = false; dark(w); }},
    {"dark, changed tiles", {{"baldur-turn-diff", 1}}, Good, [](World &w) { dark(w); CHECK(!gWrong); }},
    {"dark, GPU ahead", {{"baldur-gpu-turn", 2}}, Good, [](World &w) { dark(w); CHECK(gGpuPictures > 60 && !gGpuOff); }},
    // The late one is the one macOS has taken back: waited for before the black. Then, a picture later, one that is given up before the black.
    {"dark, GPU ahead, late unwanted", {{"baldur-gpu-turn", 2}}, LateOnce, [](World &w) { dark(w); CHECK(!gGpuOff && gGpuLate == 0); }},
    {"dark, GPU ahead, late once", {{"baldur-gpu-turn", 2}}, LateOnce, [](World &w) { w.frame(); dark(w); CHECK(!gGpuOff && gGpuLate == 1); }},
    {"dark, GPU always late", {{"baldur-gpu-turn", 2}}, Late, dark},
    {"dark, a thread of its own", {{"baldur-turn-async", 1}, {"baldur-gpu-turn", 2}}, Good, dark},
    // Compressed. 400 pictures, 11 of them given up, 10 on the canvas.
    {"packed, GPU ahead", {{"baldur-gpu-turn", 2}}, Good, [](World &w) { many(w); CHECK(gGpuPictures == 379 && gPlains < 11 && !gUnpacked && !gUnread); }, Packed},
    {"packed, GPU waited for", {{"baldur-gpu-turn", 1}}, Good, [](World &w) { many(w); CHECK(gGpuPictures == 379 && !gUnpacked); }, Packed},
    {"packed, GPU not asked for", {}, Good, [](World &w) { many(w); CHECK(gGpuPictures == 379 && !gUnpacked); }, Packed},
    {"packed, turned over", {{"baldur-gpu-turn", 2}}, Good, [](World &w) { turning(w); CHECK(gGpuPictures == 379 && !gUnpacked && !gUnread); }, Packed},
    {"packed, never a picture of the processors'", {}, Good, [](World &w) {
        for (int i = 0; i < 5; ++i) w.frame();
        baldur_panel_turn_request(0, false);                        // the picture that is shown turns round: that needs the threads
        w.check(w.surface[(w.swap - 1) % 3]);
        CHECK(gThreads == kHelpers && said("turned by 270")); }, Packed},
    {"packed, a thread of its own", {{"baldur-turn-async", 1}, {"baldur-gpu-turn", 2}}, Good, [](World &w) { turning(w); CHECK(gGpuPictures == 379 && gPacedApart > 370); }, Packed},
    {"packed, one buffer", {{"baldur-gpu-turn", 2}}, Good, [](World &w) { gFlipping = false; many(w); CHECK(!gGpuPictures && gUnpacked == 379); }, Packed},
    {"packed, GPU busy", {{"baldur-gpu-turn", 2}, {"baldur-turn-diff", 1}}, Busy, [](World &w) { turning(w); CHECK(gGpuPictures > 60 && gUnpacked > 60 && !gWrong && !gUnread); }, Packed},
    {"packed, GPU always late", {{"baldur-gpu-turn", 2}}, Late, [](World &w) { for (int i = 0; i < 60; ++i) w.frame(); CHECK(gGpuPictures == 60 && !gGpuOff && !gGpuLate); }, Packed},
    {"packed, GPU loses one", {{"baldur-gpu-turn", 2}}, Lost, [](World &w) { many(w); CHECK(gGpuPictures == 378 && gGpuLost == 1 && gUnpacked == 1 && !gGpuOff); }, Packed},
    {"packed, GPU loses many", {{"baldur-gpu-turn", 2}}, Losing, [](World &w) { many(w); CHECK(gGpuOff && gUnpacked > 360 && gUnpacked == gGpuLost && !gUnread); }, Packed},
    {"packed, GPU refuses", {{"baldur-gpu-turn", 2}}, Refuses, [](World &w) { many(w); CHECK(!gGpuPictures && gUnpacked == 379 && !gGpuOff); }, Packed},
    // Its memory is gone after hangs, for a while: macOS's swaps end with the last picture on the panel, and then it goes on.
    {"packed, GPU gone for a while", {{"baldur-gpu-turn", 2}}, Good, [](World &w) {
        for (int i = 0; i < 20; ++i) w.frame();
        const uint32_t before = gHandedOver;
        gKind = Gone;
        for (int i = 0; i < 20; ++i) w.frame(false, i % 4 == 3, true);
        CHECK(gUnread == 20 && gHandedOver == before && gDrawingInto == 3 && said("the last one stays"));
        gKind = Good;
        for (int i = 0; i < 20; ++i) w.frame();
        CHECK(gGpuPictures == 40 && !gGpuOff); }, Packed},
    // Later than any hang is found: its buffer stays out of the rotation, nobody waits for the next ones, and then it goes on.
    {"packed, GPU stuck", {{"baldur-gpu-turn", 2}}, Good, [](World &w) {
        for (int i = 0; i < 20; ++i) w.frame();
        gKind = Stuck;
        w.frame(false, false, true);
        CHECK(gByGpu.late && gGpuLate == 1 && gRotation.held != 3);
        const uint64_t start = mach_absolute_time();
        w.frame(false, false, true), w.frame(false, true, true);
        CHECK(mach_absolute_time() - start < 60000000 && gUnread == 3);
        gKind = Good;
        usleep(200000);
        for (int i = 0; i < 20; ++i) w.frame();
        CHECK(!gByGpu.late && gGpuPictures == 40 && !gGpuOff); }, Packed},
    {"packed now and then", {{"baldur-gpu-turn", 2}, {"baldur-turn-diff", 1}}, Good, [](World &w) { turning(w); CHECK(gGpuPictures > 300 && !gWrong && !gGpuOff && !gUnread); }, Both},
    {"packed now and then, GPU loses one", {{"baldur-gpu-turn", 1}}, Lost, [](World &w) { many(w); CHECK(gGpuPictures > 300 && gGpuLost == 1 && !gUnread); }, Both},
    {"packed now and then, by the processors", {{"baldur-turn-diff", 1}}, Good, [](World &w) { many(w); CHECK(gGpuPictures > 100 && gGpuPictures < 200 && gCount.cpu.count > 200 && !gWrong); }, Both},
    {"packed, dark", {{"baldur-gpu-turn", 2}}, LateOnce, [](World &w) { dark(w); CHECK(!gGpuOff && !gUnread); }, Packed},
    {"unknown value", {{"baldur-gpu-turn", 3}, {"baldur-turn-diff", 7}}, Good, [](World &w) { many(w); CHECK(!gGpuJobs && !gCount.compared); }},
};

int main(int count, char **names)
{
    // A few at a time: they mostly wait for the panel and the GPU.
    std::map<pid_t, const Scenario *> running;
    int failed = 0;
    const auto reap = [&] {
        int status = 1;
        const pid_t child = wait(&status);
        CHECK(running.count(child));
        if (status) ++failed, printf("FAILED  %s (%#x)\n", running[child]->name, status);
        running.erase(child);
    };
    for (const Scenario &s : kScenarios) {
        if (count > 1 && !strstr(s.name, names[1])) continue;
        if (running.size() == 4) reap();
        fflush(stdout);
        const pid_t child = fork();
        if (!child) {
            alarm(120);
            gArguments = s.arguments, gKind = s.kind, gKept = s.kept;
            World *w = new World;
            s.run(*w);
            printf("ok      %-42s %3u by the processors, %3u by the GPU\n", s.name, gCount.cpu.count, gGpuPictures);
            if (getenv("SHOW")) fputs(gLog.c_str(), stdout);
            fflush(stdout);
            _exit(0);
        }
        running[child] = &s;
    }
    while (!running.empty()) reap();
    puts(failed ? "FAILED" : "ok");
    return failed != 0;
}
