// SPDX-License-Identifier: BSD-2-Clause-Patent
// What the chip does after a hang. The boot program can leave it set to write a crash dump: the tablet then waits, black, for a computer that collects the
// memory (USB 05c6:900E), and only a long press of the power key ends that. With two bits cleared it restarts instead, and a restart is Android.
//
// The word is this tablet's own (live device tree: qcom_scm, qcom,dload-mode = <tcsr 0x19000>, tcsr = syscon@1fc0000) and the one our UEFI lists as
// DloadCookieAddr, with the value 0x10. The way is Linux's (drivers/firmware/qcom/qcom_scm.c: qcom_scm_set_download_mode, qcom_scm_disable_sdi; commit
// 79cb2cb8d89b says why it takes both): the secure world clears the bits, then it is told not to stop for a debugger after a watchdog's bite.
// Never read or written directly: the secure world answers a wrong address with an error, the bus may answer with a hang.
#pragma once
#include <stdint.h>

namespace baldur_hang {

constexpr uint64_t kWord = 0x1fd9000;
constexpr uint32_t kDumpBits = 3u << 4;                                                 // bit 4: the whole memory, bit 5: a small dump
constexpr uint32_t kRead = 0xc2000501, kWrite = 0xc2000502, kDebugStop = 0x42000109;    // SMCCC, SiP: two short calls and one that may be interrupted
constexpr uint64_t kInterrupted = 1;
constexpr unsigned kMostTurns = 10000;

// Also the numbers of debug.baldur_hang.
enum class After : uint32_t {NotAsked, Unknown, Dump, Restart};

struct Report {
    After after = After::NotAsked;
    int64_t read = 0, write = 0, debugStop = 0;                                         // the secure world's answers; 0 is yes
    uint32_t before = 0, now = 0;
    bool changed = false;
};

// SMC: void(uint64_t (&x)[8]), the registers x0 to x7 before and after one call.
template <class Smc> int64_t shortCall(Smc &smc, uint32_t function, uint64_t count, uint64_t a, uint64_t b, uint32_t *value)
{
    uint64_t x[8] = {function, count, a, b, 0, 0, 0, 0};
    smc(x);
    if (value && !x[0]) *value = uint32_t(x[1]);
    return int32_t(x[0]);
}

// A call that comes back when the processor had an interrupt to serve: once more, with x6 as it came and the rest as it was.
template <class Smc> int64_t longCall(Smc &smc, uint32_t function, uint64_t count, uint64_t a, uint64_t b)
{
    uint64_t x[8] = {function, count, a, b, 0, 0, 0, 0};
    for (unsigned turn = 0; turn < kMostTurns; ++turn) {
        smc(x);
        if (x[0] != kInterrupted) return x[0] ? int32_t(x[0]) : int32_t(x[1]);          // this one has a result of its own
        const uint64_t session = x[6];
        const uint64_t again[8] = {kInterrupted, count, a, b, 0, 0, session, 0};
        for (unsigned n = 0; n < 8; ++n) x[n] = again[n];
    }
    return int64_t(kInterrupted);
}

// LEVEL 0 nothing, 1 only look, 2 restart instead of a dump.
template <class Smc> Report arrange(Smc &smc, uint32_t level)
{
    Report r;
    if (!level) return r;
    r.after = After::Unknown;
    r.read = shortCall(smc, kRead, 1, kWord, 0, &r.before);
    if (r.read) return r;                                                               // what cannot be read is not written
    r.now = r.before;
    if (level >= 2) {
        if (r.before & kDumpBits) {
            r.write = shortCall(smc, kWrite, 2, kWord, r.before & ~kDumpBits, nullptr);
            r.changed = true;
            if (shortCall(smc, kRead, 1, kWord, 0, &r.now)) return r;
        }
        r.debugStop = longCall(smc, kDebugStop, 2, 1, 0);                               // 1: the watchdog's debug stop off; 0: the debug image off
    }
    r.after = r.now & kDumpBits ? After::Dump : After::Restart;
    return r;
}

}  // namespace baldur_hang
