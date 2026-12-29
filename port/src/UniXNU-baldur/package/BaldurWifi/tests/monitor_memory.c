// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test (radio_off.py builds it): the path AirDrop's packets come by, in ath12k's real wifi7/dp_mon.c. Every buffer taken from the chip's ring is either
// delivered or freed, once, whatever is wrong with the packet (ath12k/0023); a report that needs two buffers keeps what the first one said (0024); and a packet's
// strength and channel are its own, not those of the report that came last (0027).
#include "wifi7/dp_mon.c"
#include <stdio.h>
#include <stdlib.h>
#include "wifi7/hal_qcc2072.h"

static void need(bool good, const char *what) { if (!good) { printf("FAILED: %s\n", what); exit(1); } }
enum { LISTS = 4, EACH = 6, ALL = LISTS * EACH };
static struct ath12k_rx_desc_info descs[ALL];
static struct { struct sk_buff skb; unsigned freed; bool short_of_room; u8 bytes[1024]; } bufs[ALL];
static unsigned lists, counts[LISTS], missing_list = LISTS;
static u32 cookies[ALL];
static u64 addresses[ALL];
static u32 numbers;
static unsigned left;                                               // status buffers in the ring
static struct sk_buff status[2], spare;
static u8 report[2][RX_MON_STATUS_BUF_SIZE] __aligned(16);
static struct ath12k *radio;
static unsigned ended; static u16 channel; static u8 strength; static u32 number;

// --- the descriptors, as the chip lays them out
static u64 list_address(unsigned n) { return n < lists ? 0x1000 + n : 0; }
void ath12k_wifi7_hal_rx_reo_ent_buf_paddr_get(void *entry, dma_addr_t *paddr, u32 *cookie, struct ath12k_buffer_addr **next, u8 *rbm, u32 *count)
{
    *paddr = list_address(0), *cookie = 0, *rbm = 0, *count = 0;
    for (unsigned n = 0; n < lists; ++n) *count += counts[n] <= EACH ? counts[n] : 1;
}
static struct { u8 room[HAL_LINK_DESC_SIZE]; } links[LISTS];
void *ath12k_dp_link_desc_checked(struct ath12k_dp *dp, u32 bank, dma_addr_t paddr) { const unsigned n = paddr - 0x1000; return n == missing_list ? NULL : &links[n]; }
void ath12k_wifi7_hal_rx_msdu_list_get(struct ath12k *ar, void *link, void *out, u16 *count)
{
    const unsigned n = (typeof(&links[0]))link - links;
    struct hal_rx_msdu_list *list = out;
    memset(list, 0, sizeof(*list));
    for (unsigned i = 0; i < counts[n]; ++i)
        list->sw_cookie[i] = cookies[n * EACH + i], list->paddr[i] = addresses[n * EACH + i], list->msdu_info[i].msdu_len = 100;
    *count = counts[n];
}
void ath12k_wifi7_hal_rx_buf_addr_info_get(struct ath12k_buffer_addr *info, dma_addr_t *paddr, u32 *cookie, u8 *rbm)
{
    *cookie = *rbm = 0;
    if (left) { *paddr = 1, *cookie = 2 - left; return; }           // the status ring's entry
    for (unsigned n = 0; n < LISTS; ++n)
        if (info == &((struct hal_rx_msdu_link *)&links[n])->buf_addr_info) { *paddr = n + 1 < lists ? 0x1000 + (counts[n + 1] == 99 ? n : n + 1) : 0; return; }
    need(false, "an entry nobody wrote");
}
void ath12k_wifi7_hal_rx_buf_addr_info_set(struct ath12k_buffer_addr *info, dma_addr_t paddr, u32 cookie, u8 rbm) {}
struct ath12k_rx_desc_info *ath12k_dp_get_rx_desc(struct ath12k_dp *dp, u32 cookie) { return cookie < ALL ? &descs[cookie] : NULL; }
bool ath12k_wifi7_dp_rxdesc_mpdu_valid(struct ath12k_base *ab, struct hal_rx_desc *desc) { return true; }
int ath12k_dp_pkt_set_pktlen(struct sk_buff *skb, u32 size)
{
    for (unsigned n = 0; n < ALL; ++n) if (skb == &bufs[n].skb) return bufs[n].short_of_room ? -ENOMEM : 0;
    return 0;
}
static int give_back(struct ath12k_dp *dp, struct ath12k_buffer_addr *info, enum hal_wbm_rel_bm_act action) { return 0; }
void kfree_skb(struct sk_buff *skb)
{
    for (unsigned n = 0; n < ALL; ++n) if (skb == &bufs[n].skb) bufs[n].freed++;
}
void kfree_skb_list(struct sk_buff *skb) { while (skb) { struct sk_buff *next = skb->next; kfree_skb(skb); skb = next; } }

// --- the ring of reports
void lx_dma_sync(struct device *d, dma_addr_t a, size_t n, int way) {}
void ath12k_hal_srng_access_begin(struct ath12k_base *ab, struct hal_srng *ring) {}
void ath12k_hal_srng_access_end(struct ath12k_base *ab, struct hal_srng *ring) {}
void *ath12k_hal_srng_src_peek(struct ath12k_base *ab, struct hal_srng *ring) { static u32 entry[8]; return left ? entry : NULL; }
void *ath12k_hal_srng_src_get_next_entry(struct ath12k_base *ab, struct hal_srng *ring) { --left; return NULL; }
void *idr_find(const struct idr *idr, unsigned long id) { return &status[id]; }
void *idr_remove(struct idr *idr, unsigned long id) { return NULL; }
struct sk_buff *ath12k_dp_rx_alloc_mon_status_buf(struct ath12k_base *ab, struct dp_rxdma_mon_ring *ring, int *id) { *id = 0; return &spare; }

// --- the bridge
void __ath12k_dbg(struct ath12k_base *ab, enum ath12k_debug_mask mask, const char *text, ...) {}
int nw_awdl_bridge_is_active(void) { return 1; }
void nw_awdl_mon_dbg(u32 index, u32 value) {}
void nw_awdl_mon_stat_hook(u32 ppdu, u32 mpdu)
{
    const struct hal_rx_mon_ppdu_info *info = &radio->dp.mon_data.mon_ppdu_info;
    ended += ppdu, channel = info->freq, strength = info->rssi_comb, number = info->ppdu_id;
}

static u32 heard_at; static s8 heard_with; static unsigned heard;
int nw_awdl_is_action_frame(const u8 *frame, size_t len) { return 1; }
int nw_awdl_mgmt_rx_hook(const u8 *frame, size_t len, u32 freq_mhz, s8 rssi_dbm, u64 rx_ts_us) { ++heard, heard_at = freq_mhz, heard_with = rssi_dbm; return 0; }
u32 ieee80211_channel_to_freq_khz(int number, enum nl80211_band band) { return (band == NL80211_BAND_2GHZ ? 2407 + 5 * number : 5000 + 5 * number) * 1000; }
u64 lx_now_ns(void) { return 1; }

static size_t block(u8 *at, u32 tag, const void *value, size_t size)
{
    const u32 head = tag << 1 | (u32)size << 10;
    memcpy(at, &head, 4), memcpy(at + 4, value, size);
    return ALIGN(4 + size, 4);
}

static void packets(struct ath12k *ar)
{
    unsigned whole = 0, broken = 0, taken = 0, lost = 0;
    for (unsigned seed = 0; seed < 200000; ++seed) {
        srand(seed);
        const unsigned fault = rand() % 8;
        lists = 1 + rand() % LISTS, missing_list = LISTS;
        for (unsigned n = 0; n < LISTS; ++n) counts[n] = 1 + rand() % EACH;
        for (unsigned n = 0; n < ALL; ++n) {
            bufs[n].skb = (struct sk_buff){.head = bufs[n].bytes, .data = bufs[n].bytes, .tail = bufs[n].bytes, .end = bufs[n].bytes + sizeof(bufs[n].bytes)};
            bufs[n].freed = 0, bufs[n].short_of_room = false;
            descs[n] = (struct ath12k_rx_desc_info){.skb = &bufs[n].skb}, cookies[n] = n, addresses[n] = 0x9000 + n;
            ATH12K_SKB_RXCB(&bufs[n].skb)->paddr = 0x9000 + n;
        }
        const unsigned at = rand() % lists, one = at * EACH + rand() % counts[at];
        if (fault == 1) addresses[one] = 0x77;                      // another address than expected
        if (fault == 2) bufs[one].short_of_room = true;             // longer than its buffer
        if (fault == 3) missing_list = at;                          // no such list
        if (fault == 4) counts[at] = 0;                             // nothing in it
        if (fault == 5) descs[at * EACH + counts[at] - 1].skb = NULL;// nothing behind the last entry
        if (fault == 6 && at) counts[at] = 99;                      // the same list once more
        struct ath12k_mon_data *mon = &ar->dp.mon_data;
        mon->mon_last_linkdesc_paddr = 0, mon->mon_last_buf_cookie = ~0u;
        // 7: the chip says it had no room for all of it
        struct hal_reo_entrance_ring entry = {.info1 = le32_encode_bits(fault != 7 ? HAL_REO_DEST_RING_PUSH_REASON_ROUTING_INSTRUCTION : HAL_REO_DEST_RING_PUSH_REASON_ERR_DETECTED,
                                                                        HAL_REO_ENTR_RING_INFO1_RXDMA_PUSH_REASON)};
        struct sk_buff *head = NULL, *tail = NULL;
        LIST_HEAD(used);
        u32 packets_seen = 0;
        numbers = 0;
        ath12k_wifi7_dp_rx_mon_mpdu_pop(ar, 0, &entry, &head, &tail, &used, &packets_seen, &numbers);
        need(!head == !tail, "a packet has a beginning and an end, or neither: it would be neither delivered nor freed");
        unsigned delivered[ALL] = {}, chain = 0;
        for (struct sk_buff *s = head; s; s = s->next) {
            for (unsigned n = 0; n < ALL; ++n) delivered[n] += s == &bufs[n].skb;
            need(++chain <= ALL, "the packet's end is found");
            if (!s->next) need(s == tail, "its end is its last buffer");
        }
        for (unsigned n = 0; n < ALL; ++n) {
            const bool out = !descs[n].skb && !(fault == 5 && n == at * EACH + counts[at] - 1);
            need(bufs[n].freed + delivered[n] == out, out ? "a buffer taken out is delivered or freed, once" : "a buffer still in the ring is left alone");
            taken += out, lost += bufs[n].freed;
        }
        if (fault == 1 && !(descs[one].skb == NULL)) need(false, "a buffer with a wrong address is given back");
        head ? ++whole : ++broken;
    }
    printf("AirDrop's receive path: 200000 packets, %u delivered, %u with a fault given up; %u buffers taken, %u of them freed, none forgotten\n", whole, broken, taken, lost);
    need(whole > 50000 && broken > 50000, "both kinds are among them");
}

static void long_reports(struct ath12k *ar)
{
    for (unsigned n = 1; n <= 1000; ++n) {
        const struct hal_rx_ppdu_start start = {.info0 = cpu_to_le32(n), .info1 = cpu_to_le32(149 | 5745 << 16)};
        u32 level[8], done = 0, user[sizeof(struct hal_rx_ppdu_end_user_stats) / 4] = {};
        for (unsigned i = 0; i < ARRAY_SIZE(level); ++i) level[i] = 0xb5b5b5b5;            // -75 dBm wherever it stands
        memset(report, 0, sizeof(report));
        size_t a = block(report[0], HAL_RX_STATUS_BUFFER_DONE, &done, 4);
        a += block(report[0] + a, HAL_RX_PPDU_START, &start, sizeof(start));
        a += block(report[0] + a, HAL_PHYRX_RSSI_LEGACY, level, sizeof(level));
        while (a + 16 <= sizeof(report[0])) a += block(report[0] + a, HAL_DUMMY, level, 12);    // it goes on: one entry per frame of a long transmission
        size_t b = block(report[1], HAL_RX_STATUS_BUFFER_DONE, &done, 4);
        b += block(report[1] + b, HAL_RX_PPDU_END, &done, 4);
        b += block(report[1] + b, HAL_RX_PPDU_END_USER_STATS, user, sizeof(user));
        block(report[1] + b, HAL_RX_PPDU_END_STATUS_DONE, &done, 4);
        for (unsigned i = 0; i < 2; ++i) status[i] = (struct sk_buff){.head = report[i], .data = report[i], .len = sizeof(report[i]), .tail = report[i] + sizeof(report[i]), .end = report[i] + sizeof(report[i])};
        left = 2, ended = 0;
        int budget = 64;
        __ath12k_wifi7_dp_mon_process_ring(ar, 0, NULL, &budget);
        need(ended == 1, "one report over two buffers ends once");
        need(number == n && channel == 5745 && (s8)strength == -75, "what its first buffer said is kept: number, channel and strength");
    }
    puts("AirDrop's receive path: 1000 reports over two buffers keep number, channel and strength");
}

// The Mac beside the tablet at -37 dBm, and before each of its packets a report about a neighbour's network: -91 dBm, on the channel of the network in use.
static void own_strength(struct ath12k *ar)
{
    static struct { struct hal_rx_desc_qcc2072 desc; u8 frame[300]; } packet;
    unsigned dropped = 0;
    for (unsigned n = 0; n < 1000; ++n) {
        const s8 real = -30 - (int)(n % 40);
        memset(&packet, 0, sizeof(packet));
        packet.desc.msdu_end.info12 = le32_encode_bits((u8)(real + 95), RX_MSDU_END_INFO12_USER_RSSI);
        packet.desc.msdu_end.phy_meta_data = cpu_to_le32(n % 2 ? 149 | 5745 << 16 : 6 | 2437 << 16);
        packet.desc.msdu_end.info11 = le32_encode_bits(DP_RX_DECAP_TYPE_RAW, RX_MSDU_END_INFO11_DECAP_FORMAT);
        struct sk_buff *skb = &bufs[0].skb;
        *skb = (struct sk_buff){.head = (u8 *)&packet, .data = (u8 *)&packet, .len = sizeof(packet), .tail = (u8 *)(&packet + 1), .end = (u8 *)(&packet + 1)};
        struct dp_mon_mpdu mpdu = {.head = skb, .tail = skb};
        struct hal_rx_mon_ppdu_info last = {.rssi_comb = 4, .freq = 5220};
        heard = 0;
        ath12k_wifi7_dp_mon_rx_deliver(&ar->dp, &mpdu, &last, NULL);
        need(heard == 1, "the packet arrives");
        dropped += heard_with < -65 && real >= -65;
        need(heard_at == (n % 2 ? 5745 : 2437), "its channel is its own");
        need(heard_with == real, "its strength is its own");
    }
    printf("AirDrop's receive path: 1000 packets between a neighbour's reports, %u with the wrong strength\n", dropped);
}

int main(void)
{
    static struct ath12k_base ab; static struct ath12k ar; static const struct ath12k_hw_ops none; static struct ath12k_hw_params hw = {.num_rxdma_dst_ring = 1, .hw_ops = &none}; static struct ath12k_pdev pdevs[1];
    static struct ath12k_dp dp;
    static struct ath12k_dp_arch_ops ops = {.rx_link_desc_return = give_back};
    radio = &ar, ar.ab = &ab, ab.hw_params = &hw, ab.hal.ops = &hal_qcc2072_ops, ab.hal.hal_desc_sz = sizeof(struct hal_rx_desc_qcc2072), ab.dp = &dp, dp.ab = &ab, dp.ops = &ops;
    static const struct ath12k_hw_hal_params rings; ab.hal.hal_params = &rings;
    pdevs[0].ar = &ar; memcpy(ab.pdevs, pdevs, sizeof(pdevs));
    dp.hal = &ab.hal, ar.rssi_info.noise_floor = -95;
    ar.dp.dp = &dp, ar.dp.mon_data.mon_ppdu_status = DP_PPDU_STATUS_START;
    packets(&ar);
    long_reports(&ar);
    own_strength(&ar);
    return 0;
}
