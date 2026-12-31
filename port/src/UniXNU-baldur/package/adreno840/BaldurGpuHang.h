// SPDX-License-Identifier: BSD-2-Clause-Patent
// Adreno 840: when is a piece of GPU work that does not finish a hang?
//
// The boot word sets the rule for the start, `sysctl debug.baldur_gpu_hang_rule=0|2|3` changes it in a running system (GpuClock.cpp).
//   baldur-gpuhang-mode=0  or absent: the rule of NativeAdrenoSubmit::hangCheck, unchanged. Every 500 ms it looks where the command
//                          processor stands. Standing still from one look to the next is a hang, and so is a third look with progress. A single
//                          compute dispatch, during which the command processor always stands still, gets 0.5 to 1.5 s.
//   baldur-gpuhang-mode=2  the rule below. While the status register says that something behind the command processor is at work, a job gets
//                          10 s; when nothing is, two looks in a row (0.5 s) are enough. After a restart the queue that hung the GPU loses its
//                          other waiting jobs too, so that each cannot hang it again. The program's other queues go on: a browser draws its
//                          window in one and a page's WebGL in another (the author's version drops all of the program's, which leaves Chrome white).
//   baldur-gpuhang-mode=3  rule 2, and a chip that only says that it works has 2 s instead of 10. "Busy" is the same word for a long shader and for a
//                          chip that hangs (three hangs of 0x00ec2405 in m3-log130, 10 s each), so its counters are asked whether anything runs in it
//                          (GpuProgress.h). BGH_STILL_LOOKS looks in a row in which not one counter and no command processor moved are a hang.
//                          Why 2 s: the looks are 500 ms apart, and four of them must agree. Qualcomm's own driver did the same for the chips before
//                          the A6xx, with much the same counters, and a single look without a change after 200 ms was a hang. The detector inside
//                          the chip calls it one when nothing moves for 0xcfffff clocks (Qualcomm's and Linux's setting, ours too): 61 ms at 222 MHz.
//                          Counters that cannot be read, or that did not run while jobs finished, decide nothing: that is rule 2.
//                          Not proven on the tablet yet, so nothing turns it on. Rule 2 does the same sums for the log and says there when rule 3 would
//                          have restarted the chip: a job for which it says so and which finishes after all proves rule 3 wrong.
//
// The rule is counhopig's (xiaomipad-8pro-macos-linux ffa618c, BSD-2-Clause-Patent, for the Adreno 830), written anew for this driver. Two things
// differ. It looks every 250 ms there and every 500 ms here, so "0.5 s without work" is counted from the first look that saw none, not from the last
// that saw some: one unlucky look never decides. Taken from the port author's 074ea44 on 2026-12-27.
//
// Header only and free of IOKit: the host tests (tests/gpu_hang_rule.cpp, tests/gpu_hang_driver.cpp) drive exactly this code.
#ifndef BALDUR_GPU_HANG_H
#define BALDUR_GPU_HANG_H
#include <stdint.h>

enum {
    BGH_MODE_OLD = 0,
    BGH_MODE_BUSY = 2,
    BGH_MODE_STILL = 3,
    // RBBM_STATUS (dword 0x012 on A8xx) bit 22, GPU_BUSY_IGN_AHB_CP: busy, the register bus and the command processor left out. Mesa's a6xx.xml has
    // the bit at the same place in its separate A8XX description, although most bits around it moved.
    BGH_STATUS_WORKING = 1u << 22,
    BGH_CP_WORDS = 11,             // NativeAdrenoRing::progressState (6) and bvProgressState (5)
    BGH_PROGRESS_RETRIES = 3,      // as msm's DRM_MSM_HANGCHECK_PROGRESS_RETRIES
    BGH_WORKING_US = 10000000,     // no job may work longer than this without a finished fence
    BGH_IDLE_US = 400000,          // two looks in a row: the period is 500 ms, less the time a look can wait for the driver's lock
    BGH_PERIOD_US = 500000,
    BGH_STILL_LOOKS = 4,
    BGH_COUNTERS = 8,              // GpuProgress.h says which
    BGH_ASK_US = 60000000          // how long waiters ask the kernel after jobs were thrown away (longer than the 30 s a program waits)
};
enum bgh_verdict { BGH_GO_ON = 0, BGH_HUNG_IDLE = 1, BGH_HUNG_WORKING = 2, BGH_HUNG_STILL = 3 };

// One reading of the chip's counters.
struct bgh_counts {
    const char *unread;            // why there are none; null: they are in `at`
    int rang;                      // the chip's own hang detector has spoken up since the core was started. For the log only.
    uint64_t at[BGH_COUNTERS];
};

struct bgh_state {
    int armed;                     // work is pending and was seen at least once
    int idle;                      // the last look saw nothing at work; idle_us is the first such look in a row
    uint32_t fence;                // the last finished fence at that time
    unsigned retries;              // looks that saw the command processor move, of BGH_PROGRESS_RETRIES
    uint32_t cp[BGH_CP_WORDS];
    uint64_t now_us, armed_us, progress_us, idle_us;
    struct bgh_counts counts;      // of the last look
    int counts_read;               // they are numbers, not zeros of a start or of a look that could not read them
    int counts_run;                // they ran when they had to: a job was finished, or this one is at work
    unsigned still;                // looks in a row in which nothing moved
    // For the log only.
    unsigned looks, working, old_retries;
    int old_rule;                  // today's rule would have restarted the GPU by now
    uint32_t status;               // the last status word
    unsigned compared, ran;        // looks whose counters could be held against those of the look before, and those that saw them run
    uint64_t grown[BGH_COUNTERS];  // by how much since the first look
    int rang_before;               // counts.rang at the first look
    uint64_t still_rule_us;        // rule 3 would have restarted the GPU so long after the first look; 0: it would not
};

// Nothing is pending. The next job starts from the beginning, however long the GPU has rested.
static inline void bgh_rest(struct bgh_state *s) { s->armed = 0; }

// What the counters say at this look. moved: the command processor did. fresh: 1 this is a job's first look, 2 and jobs were finished since the last one.
static inline void bgh_count(struct bgh_state *s, const struct bgh_counts *now, int moved, int fresh) {
    int comparable = s->counts_read && !now->unread, ran = 0;
    unsigned i;
    // One that went down began anew, after a rest of the core or a restart: together they say nothing about the time between.
    for (i = 0; i < BGH_COUNTERS; ++i) if (now->at[i] < s->counts.at[i]) comparable = 0;
    if (fresh) {
        s->still = s->compared = s->ran = 0;
        s->still_rule_us = 0;
        s->rang_before = now->rang;
    }
    for (i = 0; i < BGH_COUNTERS; ++i) {
        const uint64_t more = comparable ? now->at[i] - s->counts.at[i] : 0;
        if (more) ran = 1;
        s->grown[i] = fresh ? 0 : s->grown[i] + more;
    }
    s->counts = *now;
    s->counts_read = !now->unread;
    if (ran) s->counts_run = 1;
    else if (comparable && fresh == 2) s->counts_run = 0;           // work was done and they stood: they do not count
    if (fresh) return;
    if (comparable) ++s->compared;
    if (ran) ++s->ran;
    if (comparable && !ran && !moved) ++s->still;
    else s->still = 0;
}

// One look while work is pending. now_us 0: there is no clock, and a look counts as one period.
static inline enum bgh_verdict bgh_look(struct bgh_state *s, uint32_t mode, uint64_t now_us, uint32_t fence, const uint32_t cp[BGH_CP_WORDS], uint32_t status,
                                        const struct bgh_counts *counts) {
    const int working = (status & BGH_STATUS_WORKING) != 0;
    const int fresh = fence != s->fence ? 2 : !s->armed;
    int moved = 0;
    unsigned i;
    if (!now_us) now_us = s->now_us + BGH_PERIOD_US;
    s->now_us = now_us;
    if (fresh) {
        s->armed = 1;
        s->fence = fence;
        s->retries = 0;
        s->armed_us = s->progress_us = now_us;
        s->looks = s->working = 0;
        s->old_retries = 0;
        s->old_rule = 0;
        s->idle = 0;
        moved = 1;                 // the words kept are another job's
    }
    for (i = 0; i < BGH_CP_WORDS; ++i) {
        if (cp[i] != s->cp[i]) moved = 1;
        s->cp[i] = cp[i];
    }
    s->status = status;
    bgh_count(s, counts, moved, fresh);
    ++s->looks;
    if (s->looks == 2) s->old_retries = 1;      // today's rule compares its second look with words of an earlier job: that counts as progress
    else if (s->looks > 2) {
        if (!moved || s->old_retries >= BGH_PROGRESS_RETRIES) s->old_rule = 1;
        else ++s->old_retries;
    }
    if (working) {
        ++s->working;
        s->idle = 0;
    } else if (!s->idle) {
        s->idle = 1;
        s->idle_us = now_us;
    }
    if (s->looks == 1) return BGH_GO_ON;
    if (working && s->counts_run && s->still >= BGH_STILL_LOOKS) {
        if (!s->still_rule_us) s->still_rule_us = now_us - s->armed_us;
        if (mode == BGH_MODE_STILL) return BGH_HUNG_STILL;
    }
    if (moved && s->retries < BGH_PROGRESS_RETRIES) {
        ++s->retries;
        s->progress_us = now_us;
        if (s->idle) s->idle_us = now_us;
        return BGH_GO_ON;
    }
    if (s->idle && now_us - s->idle_us >= BGH_IDLE_US) return BGH_HUNG_IDLE;
    if (now_us - s->progress_us >= BGH_WORKING_US) return BGH_HUNG_WORKING;
    return BGH_GO_ON;
}
#endif
