// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test (radio_off.py builds it): the chip's report about a frame on the monitor path, by which AirDrop's announcements come, is read to its end. Real are
// ath12k's dp_mon.c and the tables of both chip families with our patches: WCN7860 (this tablet's) writes tags of 32 bits, WCN7850 of 64.
#include "wifi7/dp_mon.c"
#include <stdio.h>
#include <stdlib.h>
#include "wifi7/hal_qcc2072.h"
#include "wifi7/hal_wcn7850.h"

static u8 report[2048] __aligned(16);
static size_t length;

static void need(bool good, const char *what) { if (!good) { printf("FAILED: %s\n", what); exit(1); } }

static void block(unsigned bits, u32 tag, const void *value, size_t size)
{
    const u64 head = (u64)tag << 1 | (u64)size << 10;
    const size_t wide = bits / 8;
    memcpy(report + length, &head, wide);       // little endian, as the chip
    if (value) memcpy(report + length + wide, value, size);
    length = ALIGN(length + wide + size, wide);
}

static void write_report(unsigned bits, u32 id, u64 when, u32 noise)
{
    const struct hal_rx_ppdu_start start = {.info0 = cpu_to_le32(id), .info1 = cpu_to_le32(149 | 5745 << 16), .ppdu_start_ts_31_0 = cpu_to_le32((u32)when - 300),
                                            .ppdu_start_ts_63_32 = cpu_to_le32(when >> 32)};
    struct hal_rx_ppdu_end_duration end = {.rsvd0 = {cpu_to_le32((u32)when), cpu_to_le32(when >> 32)}};
    const u32 overview = noise, done = noise;
    u32 user[sizeof(struct hal_rx_ppdu_end_user_stats) / 4], signal[8];
    for (unsigned i = 0; i < ARRAY_SIZE(user); i++) user[i] = noise;
    for (unsigned i = 0; i < ARRAY_SIZE(signal); i++) signal[i] = noise;
    memset(report, 0xff, sizeof(report));
    length = 0;
    block(bits, HAL_RX_STATUS_BUFFER_DONE, &done, 4);
    block(bits, HAL_RX_PPDU_START, &start, sizeof(start));
    block(bits, HAL_PHYRX_RSSI_LEGACY, signal, sizeof(signal));
    const size_t outer = length;                // this one's length counts all that follow it; the reader steps over its own four bytes only
    block(bits, HAL_RX_PPDU_END, &overview, 4);
    block(bits, HAL_RX_PPDU_END_USER_STATS, user, sizeof(user));
    block(bits, HAL_RXPCU_PPDU_END_INFO, &end, sizeof(end));
    const u64 all = (u64)HAL_RX_PPDU_END << 1 | (u64)(length - outer - bits / 8) << 10;
    memcpy(report + outer, &all, bits / 8);
    block(bits, HAL_RX_PPDU_END_STATUS_DONE, &done, 4);
}

int main(void)
{
    struct ath12k_base *ab = calloc(1, sizeof(*ab));
    struct ath12k *ar = calloc(1, sizeof(*ar));
    static struct ath12k_hw_params hw;
    const struct { const char *name; const struct hal_ops *ops; unsigned bits; } chips[] = {{"WCN7860", &hal_qcc2072_ops, 32}, {"WCN7850", &hal_wcn7850_ops, 64}};
    ar->ab = ab, ab->hw_params = &hw;
    for (unsigned chip = 0; chip < ARRAY_SIZE(chips); chip++) {
        unsigned ended = 0, right = 0;
        ab->hal.ops = chips[chip].ops;
        for (unsigned n = 0; n < 1000; n++) {
            struct ath12k_mon_data *mon = &ar->dp.mon_data;
            const u64 when = 0x500000000ULL + n * 65536;
            struct sk_buff skb = {};
            write_report(chips[chip].bits, 0x1200 + n, when, 0x01000193u * (n + 1));   // the other blocks hold anything
            skb.head = skb.data = report, skb.len = RX_MON_STATUS_BUF_SIZE;
            skb.tail = report + skb.len, skb.end = report + sizeof(report);
            memset(&mon->mon_ppdu_info, 0, sizeof(mon->mon_ppdu_info));
            if (ath12k_wifi7_dp_mon_parse_rx_dest(&ar->dp, mon, &skb) != HAL_RX_MON_STATUS_PPDU_DONE) continue;
            ended++;
            right += mon->mon_ppdu_info.ppdu_id == 0x1200 + n && mon->mon_ppdu_info.freq == 5745 && mon->mon_ppdu_info.tsft == when;
        }
        printf("%s, tags of %u bits: %u of 1000 reports read to their end, %u with the right number, channel and time\n", chips[chip].name, chips[chip].bits, ended, right);
        need(ended == 1000 && right == 1000, "a report about a received frame is not read");
    }
    return 0;
}
