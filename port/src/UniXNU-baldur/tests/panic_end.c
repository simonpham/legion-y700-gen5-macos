// SPDX-License-Identifier: BSD-2-Clause-Patent
// PanicEnd.h against a hypervisor's watchdog: whatever the moment of the panic, the restart comes before the bite.
#include "../package/PanicEnd.h"
#include <stdio.h>
static unsigned wrong;
#define CHECK(x) do if (!(x)) { ++wrong; printf("line %d: %s\n", __LINE__, #x); } while (0)

enum { Hz = 1000 };
static uint64_t now, last;                                  // the clock; when the watchdog was served last
static int stopped, bitten;
static uint64_t clock_(void)
{
    now += 7;
    if (now - last >= BR_WDT_TIMEOUT_MS) bitten = 1;
    return now;
}
static void serve(void) { if (!stopped && !bitten) last = now; }

int main(void)
{
    for (unsigned age = 0; age <= PanicPingEvery * Hz; age += 250)          // how long ago it was served when the panic came
        for (unsigned record = 0; record <= PanicRecordTakes * Hz; record += 250)
            for (int early = 0; early < 2; ++early) {                       // too early for a record: nobody stopped the service
                now = 1000000, last = now - age, bitten = 0, stopped = !early;
                now += early ? 0 : record;
                const uint64_t from = now;
                panic_text_stays(clock_, Hz, serve);
                CHECK(!bitten);
                CHECK(now - from >= 9 * Hz && now - from < 12 * Hz);        // long enough to read or photograph
            }
    CHECK(panic_restarts_at_once(900, 0) && panic_restarts_at_once(0, 2) && panic_restarts_at_once(900, 2));
    CHECK(!panic_restarts_at_once(0, 0) && !panic_restarts_at_once(0, 1));  // 1 only looks
    printf(wrong ? "panic end: %u wrong\n" : "panic end: ok\n", wrong);
    return wrong != 0;
}
