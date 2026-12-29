// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test (radio_off.py builds it): what the driver reads about a packet that needed two receive buffers (ath12k/0020). The chip describes the packet's end only
// in the last buffer and its beginning only in the first; the other places are old memory. So nothing may change when they do.
#include "core.h"
#include "hal.h"
#include "wifi7/hal_qcc2072.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void need(bool good, const char *what, unsigned at) { if (!good) { printf("FAILED: %s (byte %u)\n", what, at); exit(1); } }
static struct hal_rx_desc first, last;
static struct hal_rx_desc_data read_it(void)
{
    struct hal_rx_desc_data d;
    memset(&d, 0, sizeof(d));
    hal_qcc2072_ops.extract_rx_desc_data(&d, &first, &last);
    d.addr2 = NULL;                                            // where it stands, not what
    return d;
}

int main(void)
{
    struct hal_rx_desc_qcc2072 *a = &first.u.qcc2072, *b = &last.u.qcc2072;
    unsigned looked = 0, felt = 0;
    for (unsigned seed = 1; seed < 40; ++seed) {
        srand(seed);
        for (unsigned n = 0; n < sizeof(first); ++n) ((u8 *)&first)[n] = rand(), ((u8 *)&last)[n] = rand();
        const struct hal_rx_desc_data right = read_it();
        for (unsigned n = 0; n < sizeof(a->msdu_end); ++n) {
            ((u8 *)&a->msdu_end)[n] ^= 0xff;
            const struct hal_rx_desc_data d = read_it();
            need(!memcmp(&d, &right, sizeof(d)), "the packet's end is read from its first buffer", n);
            ((u8 *)&a->msdu_end)[n] ^= 0xff;
            ((u8 *)&b->msdu_end)[n] ^= 0xff;
            const struct hal_rx_desc_data e = read_it();
            felt += !!memcmp(&e, &right, sizeof(e));
            ((u8 *)&b->msdu_end)[n] ^= 0xff;
            ++looked;
        }
        for (unsigned n = 0; n < sizeof(b->mpdu_start); ++n) {
            ((u8 *)&b->mpdu_start)[n] ^= 0xff;
            const struct hal_rx_desc_data d = read_it();
            need(!memcmp(&d, &right, sizeof(d)), "the packet's beginning is read from its last buffer", n);
            ((u8 *)&b->mpdu_start)[n] ^= 0xff;
        }
    }
    need(felt > looked / 10, "the last buffer is what counts", felt);
    printf("ath12k: a packet over two buffers: %u bytes of the first one's end changed, nothing noticed; %u of the last one's count\n", looked, felt);
    return 0;
}
