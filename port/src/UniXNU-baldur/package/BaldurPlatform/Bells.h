// SPDX-License-Identifier: BSD-2-Clause-Patent
// The doorbell between the chip's processors (IPCC), our side: who has rung, and whom that wakes. One interrupt for all of them. Registers as in Linux's
// drivers/mailbox/qcom-ipcc.c. No kernel call in here (tests/bells.cpp).
#pragma once
#include <stdint.h>

namespace baldur_bell {

constexpr uint32_t kConfig = 0x08, kReceived = 0x10, kEnable = 0x14, kDisable = 0x18, kClear = 0x1c, kNobody = 0xffffffffu;
constexpr uint32_t kClearsWhenRead = 1u;                            // kConfig: a boot program may have left it on; then a ring is lost between two looks
constexpr uint32_t ring(uint32_t client, uint32_t signal) { return client << 16 | (signal & 0xffffu); }

template <unsigned Most> struct Bells {
    struct Listener {
        uint32_t client, signals;                                   // a bit for each signal, 0 to 31
        void *news;
        uint32_t rang;
    } who[Most];
    uint32_t count, strangers, stuck;                               // rings that nobody waits for; interrupts that did not come to an end

    Listener *find(uint32_t it)
    {
        const uint32_t many = __atomic_load_n(&count, __ATOMIC_ACQUIRE), signal = it & 0xffffu;
        for (uint32_t n = 0; n < many; ++n)
            if (who[n].client == it >> 16 && signal < 32 && who[n].signals >> signal & 1) return &who[n];
        return nullptr;
    }
    // One at a time. The entry is complete before the interrupt can see it, and only then the signals are let through.
    template <typename Io> bool listen(const Io &io, uint32_t client, uint32_t signals, void *news)
    {
        if (count >= Most || client > 0xffffu || !signals) return false;
        for (uint32_t n = 0; n < count; ++n)
            if (who[n].client == client && who[n].signals & signals) return false;
        who[count] = {client, signals, news, 0};
        __atomic_store_n(&count, count + 1, __ATOMIC_RELEASE);
        for (uint32_t s = 0; s < 32; ++s)
            if (signals >> s & 1) io.wr(kEnable, ring(client, s));
        return true;
    }
    // In the interrupt. TELL(news) wakes whoever waits. A ring that nobody waits for is switched off, or it would come for ever.
    template <typename Io, typename Tell> void answer(const Io &io, Tell tell)
    {
        for (unsigned n = 0; n < 64; ++n) {
            const uint32_t it = io.rd(kReceived);
            if (it == kNobody) return;
            io.wr(kClear, it);
            if (Listener *const l = find(it)) (void)__atomic_add_fetch(&l->rang, 1, __ATOMIC_RELAXED), tell(l->news);
            else ++strangers, io.wr(kDisable, it);
        }
        ++stuck;
    }
    template <typename Io> void off(const Io &io) const
    {
        for (uint32_t n = 0; n < count; ++n)
            for (uint32_t s = 0; s < 32; ++s)
                if (who[n].signals >> s & 1) io.wr(kDisable, ring(who[n].client, s));
    }
    uint32_t rang(uint32_t client) const
    {
        uint32_t all = 0;
        for (uint32_t n = 0; n < __atomic_load_n(&count, __ATOMIC_ACQUIRE); ++n)
            if (who[n].client == client) all += __atomic_load_n(&who[n].rang, __ATOMIC_RELAXED);
        return all;
    }
};

}  // namespace baldur_bell
