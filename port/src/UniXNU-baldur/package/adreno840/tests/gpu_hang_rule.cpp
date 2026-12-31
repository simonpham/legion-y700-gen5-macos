// SPDX-License-Identifier: BSD-2-Clause-Patent
// BaldurGpuHang.h: which work that does not finish is a hang, looked at every 500 ms.
#include <cstdio>
#include <cstdlib>
#include "../BaldurGpuHang.h"
#define CHECK(ok) do { if (!(ok)) { std::printf("FAILED line %d: %s\n", __LINE__, #ok); std::exit(1); } } while (0)
constexpr uint32_t Works = 0x00ec2405, Rests = 0x00000005;     // the status at the hang of m3-log14, and a command processor alone

// The chip's counters, as the board reads them. work(): something ran.
struct Counters {
    bgh_counts now = {};
    Counters() { for (uint64_t &n : now.at) n = 1000; }
    void work(unsigned which = 2) { now.at[which] += 77; }
};
// A job of the past, so that the rule has seen the counters run.
static void before(bgh_state &s, Counters &c, uint32_t mode)
{
    const uint32_t cp[BGH_CP_WORDS] = {};
    CHECK(bgh_look(&s, mode, 5000000, 39, cp, Works, &c.now) == BGH_GO_ON);
    c.work();
    CHECK(bgh_look(&s, mode, 5500000, 40, cp, Works, &c.now) == BGH_GO_ON);
    c.work();                                                  // until job 41 begins
}
constexpr auto kStands = [](unsigned, Counters &) {};
constexpr auto kRuns = [](unsigned, Counters &c) { c.work(); };
constexpr auto kUnread = [](unsigned, Counters &c) { c.now = {}; c.now.unread = "no power"; };
// Looks until the verdict; returns after how many ms of the job it came, 0 for never within 30 s.
template <typename Status, typename Moves, typename Counts>
static unsigned judge(uint32_t mode, Status status, Moves moves, Counts counts, bgh_verdict *verdict, bgh_state *out = nullptr, bool seen = true)
{
    bgh_state s = {};
    Counters c;
    if (seen) before(s, c, mode);
    uint32_t cp[BGH_CP_WORDS] = {1, 2, 3};
    for (unsigned ms = 100; ms < 30000; ms += 500) {
        if (moves(ms)) ++cp[4];
        counts(ms, c);
        *verdict = bgh_look(&s, mode, uint64_t(ms) * 1000 + 7000000, 41, cp, status(ms), &c.now);
        if (out) *out = s;
        if (*verdict) return ms;
    }
    return 0;
}
int main()
{
    bgh_verdict v;
    bgh_state s;
    const auto never = [](unsigned) { return false; };
    const auto works = [](unsigned) { return Works; };
    const auto rests = [](unsigned) { return Rests; };
    // Rule 2, whatever the counters say, and rule 3 for a chip whose counters run or cannot be read.
    for (int how = 0; how < 5; ++how) {
        const uint32_t mode = how < 3 ? BGH_MODE_BUSY : BGH_MODE_STILL;
        const auto counts = [&](unsigned ms, Counters &c) { how % 3 == 0 ? kUnread(ms, c) : how % 3 == 1 ? kRuns(ms, c) : kStands(ms, c); };
        CHECK(judge(mode, rests, never, counts, &v) == 600 && v == BGH_HUNG_IDLE);                              // stopped: found at the second look
        CHECK(judge(mode, works, never, counts, &v, &s) == 10100 && v == BGH_HUNG_WORKING && s.old_rule);       // endless: 10 s, and no longer
        CHECK(judge(mode, [](unsigned ms) { return ms < 3000 ? Works : Rests; }, never, counts, &v) == 3600 && v == BGH_HUNG_IDLE);     // worked, then stopped
        CHECK(judge(mode, [](unsigned ms) { return ms == 2100 ? Rests : Works; }, never, counts, &v) == 10100);  // one unlucky look decides nothing
        CHECK(judge(mode, rests, [](unsigned ms) { return ms < 1500; }, counts, &v) == 1600 && v == BGH_HUNG_IDLE);     // the CP moved, then stood
    }
    // Rule 3: "busy", and nothing runs in it. Four looks in a row, 2 s after the first one.
    CHECK(judge(BGH_MODE_STILL, works, never, kStands, &v, &s) == 2100 && v == BGH_HUNG_STILL && s.compared == 4 && !s.ran && s.still_rule_us == 2000000);
    CHECK(judge(BGH_MODE_BUSY, works, never, kStands, &v, &s) == 10100 && s.still_rule_us == 2000000);              // rule 2 only notes it
    CHECK(judge(BGH_MODE_BUSY, works, never, kRuns, &v, &s) == 10100 && !s.still_rule_us && s.ran == 20 && s.grown[2] == 20 * 77);
    // It worked for 5 s, then it hung.
    CHECK(judge(BGH_MODE_STILL, works, never, [](unsigned ms, Counters &c) { if (ms < 5000) c.work(); }, &v) == 6600 && v == BGH_HUNG_STILL);
    // Whichever counter it is, once in four looks is enough to go on for the 10 s.
    for (unsigned which = 0; which < BGH_COUNTERS; ++which) {
        const auto seldom = [&](unsigned ms, Counters &c) { if (ms / 500 % 4 == 0) c.work(which); };
        CHECK(judge(BGH_MODE_STILL, works, never, seldom, &v, &s) == 10100 && v == BGH_HUNG_WORKING && !s.still_rule_us);
    }
    // So is one look that could not read them, or saw the CP move, or saw them begin anew.
    CHECK(judge(BGH_MODE_STILL, works, never, [](unsigned ms, Counters &c) { c.now.unread = ms == 1600 ? "no power" : nullptr; }, &v) == 4100 && v == BGH_HUNG_STILL);
    CHECK(judge(BGH_MODE_STILL, works, [](unsigned ms) { return ms == 1600; }, kStands, &v) == 3600 && v == BGH_HUNG_STILL);
    CHECK(judge(BGH_MODE_STILL, works, never, [](unsigned ms, Counters &c) { if (ms == 1600) c.now = {}; }, &v, &s) == 3600 && v == BGH_HUNG_STILL &&
          s.compared == 6 && !s.ran && !s.grown[2]);
    // Counters that nobody has seen run are no witness. They are one as soon as they run once.
    CHECK(judge(BGH_MODE_STILL, works, never, kStands, &v, nullptr, false) == 10100 && v == BGH_HUNG_WORKING);
    CHECK(judge(BGH_MODE_STILL, works, never, [](unsigned ms, Counters &c) { if (ms == 1100) c.work(); }, &v, nullptr, false) == 3100 && v == BGH_HUNG_STILL);
    {   // Nor are those that ran once and stood while jobs finished, as after a rest of the core that switched them off.
        bgh_state t = {};
        Counters c;
        const uint32_t cp[BGH_CP_WORDS] = {};
        before(t, c, BGH_MODE_STILL);
        CHECK(bgh_look(&t, BGH_MODE_STILL, 6000000, 41, cp, Works, &c.now) == BGH_GO_ON && t.counts_run);
        CHECK(bgh_look(&t, BGH_MODE_STILL, 6500000, 42, cp, Works, &c.now) == BGH_GO_ON && !t.counts_run);
        for (unsigned look = 1; look < 20; ++look) CHECK(bgh_look(&t, BGH_MODE_STILL, 6500000 + look * 500000, 42, cp, Works, &c.now) == BGH_GO_ON);
        // A job after a pause during which nothing was finished says nothing about them.
        bgh_state u = {};
        before(u, c, BGH_MODE_STILL);
        bgh_rest(&u);
        CHECK(bgh_look(&u, BGH_MODE_STILL, 9000000, 40, cp, Works, &c.now) == BGH_GO_ON && u.counts_run && !u.compared);
    }
    {   // A new job starts from the beginning, and so does one after a rest.
        bgh_state t = {};
        uint32_t cp[BGH_CP_WORDS] = {};
        uint64_t now = 1000000;
        Counters c;
        for (uint32_t mode = BGH_MODE_BUSY; mode <= BGH_MODE_STILL; ++mode) {
            for (uint32_t fence = 1; fence < 60; ++fence, now += 500000) CHECK(bgh_look(&t, mode, now, fence, cp, Rests, &c.now) == BGH_GO_ON);
            bgh_rest(&t);
            CHECK(bgh_look(&t, mode, now + 60000000, 59, cp, Rests, &c.now) == BGH_GO_ON);
            now += 60500000;
        }
    }
    std::puts("ok");
}
