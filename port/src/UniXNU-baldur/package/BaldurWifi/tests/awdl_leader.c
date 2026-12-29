// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test (core_runtime.py builds it): whom the tablet follows in AirDrop. Its leader stays while it is heard about as well as before (core/0021), a device
// that was always too weak is never followed, and one that really goes away is left. The announcements are the module's own, sent by a second device.
#include <stdio.h>
#include <stdlib.h>
#include "nw_awdl_proto.h"

static void need(bool good, const char *what) { if (!good) { printf("FAILED: %s\n", what); exit(1); } }
static struct nw_awdl_proto tablet, mac;
static uint64_t now_us = 1000000;

static void announce(int strength)
{
    static uint8_t frame[2048];
    size_t length = 0;
    struct nw_awdl_rx_meta meta;
    now_us += 110000;
    need(!nw_awdl_proto_build_mif(&mac, now_us, frame, sizeof(frame), &length), "the other device announces itself");
    need(nw_awdl_classify_rx_frame(frame, length, 5745, strength, now_us, &meta) != 0, "it is read");
    need(!nw_awdl_proto_ingest_rx(&tablet, &meta, frame, length, now_us / 1000), "and taken in");
}

static unsigned changes(int from, int to)
{
    unsigned count = 0;
    bool leads = nw_awdl_proto_is_master(&tablet);
    for (unsigned n = 0; n < 1000; ++n) {
        announce(from + rand() % (to - from + 1));
        if (nw_awdl_proto_is_master(&tablet) != leads) ++count, leads = !leads;
    }
    return count;
}

int main(void)
{
    const uint8_t a[6] = {2, 0, 0, 0, 0, 1}, b[6] = {2, 0, 0, 0, 0, 2};
    nw_awdl_proto_init(&tablet, a, 1000), nw_awdl_proto_init(&mac, b, 1000);
    nw_awdl_proto_set_enabled(&tablet, true, 1, 1000), nw_awdl_proto_set_enabled(&mac, true, 1, 1000);
    mac.election.self_metric = mac.election.master_metric = 500;
    announce(-66);
    need(nw_awdl_proto_is_master(&tablet), "a weak device is not followed");
    announce(-60);
    need(!nw_awdl_proto_is_master(&tablet), "a near one is");
    const unsigned border = changes(-70, -60);
    printf("AirDrop's leader: 1000 announcements between -70 and -60 dBm, %u changes\n", border);
    need(!border, "at the border it stays the leader");
    announce(-71);
    need(nw_awdl_proto_is_master(&tablet), "one that went away is left");
    need(!changes(-90, -66), "and not followed again before it is near");
    return 0;
}
