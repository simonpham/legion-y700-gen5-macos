// SPDX-License-Identifier: BSD-2-Clause-Patent
// A session the core has given up is ended for the supplicant, too, once, and a living one is left alone. The function is BaldurWifi.cpp's own: run.sh cuts it out.
#include <cassert>
#include <cerrno>
#include <cstdint>
#include <cstdio>

using errno_t = int;
struct Client { uint64_t session; uint32_t unit; bool ended; };
struct nw_control_stats { unsigned long long active_session, tx_full, events, replies, send_retries; };
enum { CTL_DATA_EOR = 2 };
static Client *gClient;
static int *gControlLock, *gControl, locks, answer;
static uint64_t inTheCore;
static unsigned sent, sentTo;
static void IOLockLock(int *) { assert(++locks == 1); }
static void IOLockUnlock(int *) { assert(--locks == 0); }
static void nw_wifi_control_stats_get(nw_control_stats *stats) { assert(!locks); stats->active_session = inTheCore; }
static errno_t ctl_enqueuedata(int *, uint32_t unit, void *data, size_t length, uint32_t flags)
{
    assert(!locks && data && length == 1 && flags == CTL_DATA_EOR);
    if (!answer) ++sent, sentTo = unit;
    return answer;
}
#define WLOG(...) ((void)0)
#include "ended.inc"

int main()
{
    assert(!endLostSession());                                  // nobody there
    Client one = {7, 1, false}, two = {8, 2, false};
    gClient = &one, inTheCore = 7;
    assert(!endLostSession() && !sent);                         // alive
    inTheCore = 0, answer = ENOBUFS;
    assert(!endLostSession() && !one.ended);                    // no room for the message: later
    answer = 0;
    assert(endLostSession() && one.ended && sent == 1 && sentTo == 1);
    assert(!endLostSession() && sent == 1);                     // once
    gClient = &two, inTheCore = 8;
    assert(!endLostSession() && sent == 1);                     // the next one lives
    inTheCore = 9;
    assert(endLostSession() && sent == 2 && sentTo == 2);       // another one has the core meanwhile
    std::puts("lost session: passed");
}
