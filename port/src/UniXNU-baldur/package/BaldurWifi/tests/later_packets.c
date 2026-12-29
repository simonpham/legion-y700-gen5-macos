// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test (radio_off.py builds it): the router put several packets into one. The chip names the sender in the first one's buffer only, the others hold old memory
// there; the ring's own entry is right for all. ath12k's real dp_rx.c must hand every one of them on with its sender: mac80211 drops a packet without (ath12k/0025).
#include "dp_rx.c"
#include <stdio.h>
#include <stdlib.h>

static void need(bool good, const char *what) { if (!good) { printf("FAILED: %s\n", what); exit(1); } }
static struct ieee80211_sta router;
static struct ath12k_dp_peer known = {.sta = &router};
static unsigned with, without;
struct ath12k_dp_peer *ath12k_dp_peer_find_by_peerid(struct ath12k_pdev_dp *dp, u16 id) { return id == 5 ? &known : NULL; }
void ieee80211_rx_napi(struct ieee80211_hw *hw, struct ieee80211_sta *sta, struct sk_buff *skb, struct napi_struct *napi) { sta == &router ? ++with : ++without; }
void __ath12k_dbg(struct ath12k_base *ab, enum ath12k_debug_mask mask, const char *text, ...) {}
void ath12k_dbg_dump(struct ath12k_base *ab, enum ath12k_debug_mask mask, const char *text, const char *prefix, const void *bytes, size_t n) {}

int main(void)
{
    static struct ath12k_base ab; static struct ath12k ar; static struct ath12k_dp dp; static struct ath12k_hw ah; static struct ieee80211_hw hw;
    static u8 bytes[2048];
    ar.ab = &ab, ar.ah = &ah, ah.hw = &hw, dp.ab = &ab, ar.dp.dp = &dp, ar.dp.hw = &hw;
    for (unsigned n = 0; n < 1000; ++n) {
        struct sk_buff skb = {.head = bytes, .data = bytes, .len = 1500, .tail = bytes + 1500, .end = bytes + sizeof(bytes)};
        struct ieee80211_rx_status status = {.band = NL80211_BAND_5GHZ};
        const bool first = n % 8 == 0;
        struct hal_rx_desc_data info = {.rx_status = &status, .decap_type = DP_RX_DECAP_TYPE_ETHERNET2_DIX, .peer_id = first ? 5 : n * 37 % 4096};
        ATH12K_SKB_RXCB(&skb)->peer_id = 5;
        ath12k_dp_rx_deliver_msdu(&ar.dp, NULL, &skb, &info);
    }
    printf("ath12k: 1000 packets, 8 in one: %u handed on with their sender, %u without\n", with, without);
    need(with == 1000, "a later packet of a bundle has no sender and is dropped");
    return 0;
}
