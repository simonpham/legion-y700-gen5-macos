// SPDX-License-Identifier: BSD-2-Clause-Patent
// A call to an idle core that waits a moment, because it is often not needed. When a thread becomes ready the scheduler calls the core it ran on last. But the
// core that made it ready is often about to go idle itself, or is only up for an interrupt: it finds the thread in their common queue, runs it, and the other
// core wakes for nothing. XNU therefore asks for a "deferred" signal and takes it back when the calling core runs the thread first (sched_prim.c,
// pset_cancel_deferred_dispatch). Apple's cores have such a signal, sent after 64 us. The GIC has none, and here every one went out at once.
//
// So the calling core keeps the call and lets its own timer ring for it. It shares that timer with the kernel: whoever is earlier. Three things end the wait:
// the ring (the call goes out), the calling core going idle (it goes out too: the called core is waited for until it has come, and this core would only wake
// again to call it), and the kernel taking it back.
//
// Interrupts are off on the calling core in all of this, so a core's own fields have one owner. Only `waiting` is shared: another core may take a call back.
#pragma once
#include <stdint.h>

namespace baldur_idle {

struct CallsKept {uint64_t kept, taken, rang, idle;};       // asked to wait; of those taken back; sent by the timer; sent because the core went idle

// Board: now(), timer() and setTimer(at) of this core, in ticks of the counter; call(from, to).
template <class Board, unsigned N> class CallLater {
    struct alignas(128) Core {
        uint32_t waiting;                       // cores to call, one bit each
        bool armed;                             // this core's timer rings for them at `due`, or before that for the kernel
        uint64_t due, kernel;                   // when; and when the kernel wants its own ring
        CallsKept count;
    } core_[N] = {};

    static void add(uint64_t &count, uint64_t n = 1) { __atomic_fetch_add(&count, n, __ATOMIC_RELAXED); }

    // Everything that still waits goes out.
    unsigned send(Board &board, unsigned self)
    {
        unsigned sent = 0;
        core_[self].armed = false;
        for (uint32_t to = __atomic_exchange_n(&core_[self].waiting, 0, __ATOMIC_ACQ_REL); to; to &= to - 1, ++sent) board.call(self, unsigned(__builtin_ctz(to)));
        return sent;
    }

public:
    void keep(Board &board, unsigned self, unsigned to, uint64_t wait)
    {
        Core &core = core_[self];
        add(core.count.kept);
        (void)__atomic_fetch_or(&core.waiting, 1u << to, __ATOMIC_ACQ_REL);
        if (core.armed) return;                 // the older one sets the pace
        core.armed = true;
        core.due = board.now() + wait;
        core.kernel = board.timer();
        if (core.due < core.kernel) board.setTimer(core.due);
    }

    // The kernel sets this core's timer.
    void timer(Board &board, unsigned self, uint64_t at)
    {
        Core &core = core_[self];
        core.kernel = at;
        board.setTimer(core.armed && core.due < at ? core.due : at);
    }

    // This core's timer rings. True: only for a call, the kernel need not hear of it.
    bool ring(Board &board, unsigned self)
    {
        Core &core = core_[self];
        const uint64_t now = board.now();
        if (!core.armed || now < core.due) return false;            // the kernel's; it sets the timer again when it has dealt with it, always
        add(core.count.rang, send(board, self));
        if (core.kernel <= now) return false;
        board.setTimer(core.kernel);
        return true;
    }

    // This core stands still with its interrupts masked, and its timer is used otherwise: no ring would come. The timer is not touched, whoever took it sets it again.
    void stand(Board &board, unsigned self)
    {
        if (core_[self].armed) add(core_[self].count.idle, send(board, self));
    }

    // This core has nothing to do any more.
    void idle(Board &board, unsigned self)
    {
        Core &core = core_[self];
        if (!core.armed) return;
        add(core.count.idle, send(board, self));
        board.setTimer(core.kernel);
    }

    // The kernel needs that core no longer, whoever wanted to call it. The caller's timer may still ring for it once, for nobody.
    void takeBack(Board &board, unsigned self, unsigned to)
    {
        for (unsigned n = 0; n < N; ++n) {
            Core &core = core_[n];
            if (!(__atomic_load_n(&core.waiting, __ATOMIC_ACQUIRE) >> to & 1)) continue;
            if (__atomic_fetch_and(&core.waiting, ~(1u << to), __ATOMIC_ACQ_REL) >> to & 1) add(core_[self].count.taken);
        }
        Core &own = core_[self];
        if (!own.armed || __atomic_load_n(&own.waiting, __ATOMIC_ACQUIRE)) return;
        own.armed = false;
        board.setTimer(own.kernel);
    }

    CallsKept counts() const
    {
        CallsKept all = {};
        for (const Core &core : core_) {
            all.kept += __atomic_load_n(&core.count.kept, __ATOMIC_RELAXED), all.taken += __atomic_load_n(&core.count.taken, __ATOMIC_RELAXED);
            all.rang += __atomic_load_n(&core.count.rang, __ATOMIC_RELAXED), all.idle += __atomic_load_n(&core.count.idle, __ATOMIC_RELAXED);
        }
        return all;
    }
};

}  // namespace baldur_idle
