// SPDX-License-Identifier: BSD-2-Clause-Patent
// Who has read how far in the list of networks.
//
// macOS asks for the list one network at a time (Apple80211 request 11) until EIO. Both functions of its library that do so (Apple80211Scan and the one behind
// Apple80211ScanAsync, 27.2) ask in one loop on one thread, 10,000 times at most, and airportd runs them on several threads at once. With one place for all of
// them two readers each got a part of the networks, and a scan asked for by a third began the list anew under both. So each thread has a place of its own.
//
// - The core replaces the list as a whole when a scan ends: whoever is in the middle begins anew, and gets a network twice rather than not at all.
// - A thread that has not asked for a second has left its list unread and begins anew too. A list takes milliseconds.
// - More places than readers. When all are taken, the one that has waited longest is given away; its owner begins anew.
// No lock: only the thread a place belongs to moves it, and giving one away is one exchange. Host-tested: tests/scan_list.cpp.
#ifndef BALDUR_SCAN_READERS_H
#define BALDUR_SCAN_READERS_H
#include <stdint.h>

class ScanReaders {
public:
    static constexpr unsigned kPlaces = 8;
    static constexpr uint64_t kLeftMs = 1000;

    // The network this thread reads next.
    unsigned next(uint64_t thread, uint64_t nowMs)
    {
        Place *mine = find(thread);
        if (!mine) mine = take(thread);
        const uint32_t list = __atomic_load_n(&list_, __ATOMIC_ACQUIRE);
        const uint64_t asked = __atomic_exchange_n(&mine->askedMs, nowMs, __ATOMIC_ACQ_REL);
        if (__atomic_exchange_n(&mine->list, list, __ATOMIC_RELAXED) != list || nowMs - asked > kLeftMs) __atomic_store_n(&mine->next, 0u, __ATOMIC_RELAXED);
        return __atomic_load_n(&mine->next, __ATOMIC_RELAXED);
    }
    void read(uint64_t thread, unsigned next)                   // it has read all before this one
    {
        if (Place *mine = find(thread)) __atomic_store_n(&mine->next, next, __ATOMIC_RELAXED);
    }
    void over(uint64_t thread)                                  // at its end, or about to begin anew
    {
        Place *mine = find(thread);
        if (mine) __atomic_store_n(&mine->thread, 0ull, __ATOMIC_RELEASE);
    }
    void listReplaced() { __atomic_add_fetch(&list_, 1u, __ATOMIC_ACQ_REL); }

private:
    struct Place { uint64_t thread, askedMs; uint32_t list, next; };
    Place place_[kPlaces] = {};
    uint32_t list_ = 0;

    Place *find(uint64_t thread)
    {
        for (Place &p : place_)
            if (__atomic_load_n(&p.thread, __ATOMIC_ACQUIRE) == thread) return &p;
        return nullptr;
    }
    Place *take(uint64_t thread)                                // ends: an exchange fails only when another thread's went through
    {
        for (;;) {
            Place *best = nullptr;
            uint64_t owner = 0, asked = 0;
            for (Place &p : place_) {
                const uint64_t held = __atomic_load_n(&p.thread, __ATOMIC_ACQUIRE);
                const uint64_t since = held ? __atomic_load_n(&p.askedMs, __ATOMIC_ACQUIRE) : 0;
                if (best && (!owner || (held && since >= asked))) continue;     // a free one is always better
                best = &p;
                owner = held;
                asked = since;
            }
            if (!__atomic_compare_exchange_n(&best->thread, &owner, thread, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) continue;
            __atomic_store_n(&best->next, 0u, __ATOMIC_RELAXED);
            return best;
        }
    }
};
#endif
