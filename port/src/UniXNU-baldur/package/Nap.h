// SPDX-License-Identifier: BSD-2-Clause-Patent
// A thread's rest that news end, over a counter of news. Whoever has some stores them, adds one and wakes; an interrupt may do that too. The one who rests notes the
// counter BEFORE it looks at what may be new, and gives that number here: news since then, also just before the rest begins, end it at once.
#pragma once
#include <kern/clock.h>
#include <kern/thread.h>
#include <stdint.h>

static inline void baldur_news(volatile uint32_t *news)
{
    (void)__atomic_add_fetch(news, 1, __ATOMIC_SEQ_CST);
    (void)thread_wakeup((event_t)(uintptr_t)news);
}

static inline void baldur_nap(volatile uint32_t *news, uint32_t noted, uint32_t ms)
{
    assert_wait_timeout((event_t)(uintptr_t)news, THREAD_UNINT, ms, NSEC_PER_MSEC);
    if (__atomic_load_n(news, __ATOMIC_SEQ_CST) != noted) (void)thread_wakeup((event_t)(uintptr_t)news);
    (void)thread_block(THREAD_CONTINUE_NULL);
}
