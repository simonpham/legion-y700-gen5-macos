// SPDX-License-Identifier: BSD-2-Clause-Patent
// How a panic ends (BootLog.c, BootReset.c). From the moment its record is written nobody serves the hypervisor's watchdog any more, so that a machine that
// stands still is reset all the same. But that reset can end in the chip's crash-dump mode, black until somebody holds the power key: 28 December 2026,
// 07:28. The restart by firmware call, the way of every ordinary restart, has to come before it.
#pragma once
#include <stdint.h>
#include "BootResetCore.h"

enum {
  PanicPingEvery = 10,      // s: the last service may be that old (BootReset.c, wdt_thread)
  PanicRecordTakes = 5,     // s, with much to spare
  PanicTextStays = 10,      // s on the screen when somebody may be reading it
};
_Static_assert((PanicPingEvery + PanicRecordTakes + PanicTextStays) * 1000 < BR_WDT_TIMEOUT_MS, "the watchdog would be first");

// baldur-lab=<s>: nobody is at the tablet. baldur-hang=2: a crash restarts it, whatever it takes. Then nothing follows the record but the restart; the way
// through XNU's debugger can stand still (docs/baldur-sleep.md).
static inline int panic_restarts_at_once(uint32_t lab, uint32_t hang) { return lab != 0 || hang >= 2; }

static inline void panic_text_stays(uint64_t (*clock)(void), uint64_t hz, void (*serve)(void)) {
  const uint64_t start = clock();
  uint64_t now = start, served = 0;
  do {
    if (!served || now - served > 5 * hz) { serve(); served = now; }   // for the panic that came too early for a record: there it is still served
    now = clock();
  } while (now - start < PanicTextStays * hz);
}
