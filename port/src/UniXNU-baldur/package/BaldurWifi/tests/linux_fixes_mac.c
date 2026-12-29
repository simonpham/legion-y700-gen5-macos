// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test (radio_off.py builds it): two of Linux's corrections in ath12k's real mac.c (ath12k/0021 and 0022). This file is the firmware and the router.
#include "mac.c"
#include <stdio.h>
#include <stdlib.h>
#include "lx_plat.h"

static u64 now(void) { return 1; }
static void rest(unsigned n) {}
static const struct lx_platform platform = { .now_ms = now, .sleep_ms = rest };
static void need(bool good, const char *what) { if (!good) { printf("FAILED: %s\n", what); exit(1); } }

static struct ath12k_base ab;
static struct ath12k ar;
static struct ath12k_hw ah;
static struct ath12k_pdev pdev;
static struct ieee80211_hw hw;
static struct wiphy wiphy;
static struct ath12k_hw_params params;
static struct ieee80211_supported_band band;
static struct ieee80211_sband_iftype_data ours;
static struct ieee80211_channel channel = {.band = NL80211_BAND_5GHZ, .center_freq = 5180, .max_power = 20};
static struct ieee80211_chanctx_conf context;
static struct { struct ieee80211_vif vif; u8 room[sizeof(struct ath12k_vif)]; } interface;
static struct { struct ieee80211_sta sta; u8 room[sizeof(struct ath12k_sta)]; } router;
static struct ath12k_link_vif arvif;
static unsigned starts, restarts;

int ath12k_wmi_vdev_start(struct ath12k *a, struct wmi_vdev_start_req_arg *arg, bool restart)
{
    restart ? ++restarts : ++starts;
    complete(&a->vdev_setup_done);
    return 0;
}
void __ath12k_dbg(struct ath12k_base *b, enum ath12k_debug_mask mask, const char *text, ...) {}
bool ath12k_wmi_supports_6ghz_cc_ext(struct ath12k *a) { return false; }
int ath12k_wmi_vdev_set_param_cmd(struct ath12k *a, u32 vdev, u32 param, u32 value) { return 0; }

int main(void)
{
    lx_plat = &platform;
    struct ath12k_vif *ahvif = (void *)interface.vif.drv_priv;
    struct ath12k_sta *ahsta = (void *)router.sta.drv_priv;
    hw.wiphy = &wiphy, ah.hw = &hw, ab.hw_params = &params;
    ar.ah = &ah, ar.ab = &ab, ar.pdev = &pdev, pdev.ar = &ar, ar.num_tx_chains = ar.num_rx_chains = 2;
    init_completion(&ar.vdev_setup_done);
    interface.vif.type = NL80211_IFTYPE_STATION;
    interface.vif.link_conf[0] = &interface.vif.bss_conf;
    interface.vif.bss_conf.vif = &interface.vif;
    interface.vif.bss_conf.chanctx_conf = &context;
    ahvif->vdev_type = WMI_VDEV_TYPE_STA, ahvif->ah = &ah, ahvif->vif = &interface.vif;
    arvif.ahvif = ahvif, arvif.ar = &ar;
    context.def = (struct cfg80211_chan_def){.chan = &channel, .width = NL80211_CHAN_WIDTH_80, .center_freq1 = 5210};
    interface.vif.bss_conf.chanreq.oper = context.def;

    // 0021: joining a network, then the router changes the width of its channel, twenty times.
    need(!ath12k_mac_vdev_start(&arvif, &context) && starts == 1 && ar.num_started_vdevs == 1, "one interface was started");
    for (unsigned n = 0; n < 20; ++n) need(!ath12k_mac_vdev_restart(&arvif, &context), "started again");
    need(restarts == 20 && ar.num_started_vdevs == 1, "a restart is not another interface: every question for statistics would wait 3 s");

    // 0022: a router with every combination of the four MCS 15 bits, and a chip with every combination.
    band.band = NL80211_BAND_5GHZ, band.n_iftype_data = 1;
    ours.types_mask = BIT(NL80211_IFTYPE_STATION), ours.eht_cap.has_eht = true;
    band.iftype_data = &ours;
    ar.mac.sbands[NL80211_BAND_5GHZ] = band;
    for (unsigned n = 0; n < NL80211_EHT_NSS_MAX; ++n) arvif.bitrate_mask.control[NL80211_BAND_5GHZ].eht_mcs[n] = 0xffff;
    struct ath12k_link_sta arsta = {.ahsta = ahsta, .arvif = &arvif};
    router.sta.link[0] = &router.sta.deflink;
    struct ieee80211_link_sta *link = &router.sta.deflink;
    link->sta = &router.sta, link->rx_nss = 2, link->bandwidth = IEEE80211_STA_RX_BW_80;
    link->he_cap.has_he = link->eht_cap.has_eht = true;
    unsigned kept = 0;
    for (unsigned theirs = 0; theirs < 16; ++theirs)
        for (unsigned own = 0; own < 16; ++own) {
            struct ath12k_wmi_peer_assoc_arg arg = {};
            for (unsigned n = 0; n < sizeof(link->eht_cap.eht_cap_elem.phy_cap_info); ++n) link->eht_cap.eht_cap_elem.phy_cap_info[n] = 0;
            link->eht_cap.eht_cap_elem.phy_cap_info[6] = 0x87 | theirs << 3;
            ours.eht_cap.eht_cap_elem.phy_cap_info[6] = own << 3;
            ath12k_peer_assoc_h_eht(&ar, &arvif, &arsta, &arg);
            const u8 told = ((u8 *)arg.peer_eht_cap_phy)[6];
            need(arg.eht_flag && (told & 0x87) == 0x87, "everything else about the router is passed on");
            need((told >> 3 & 15) == (theirs & own), "MCS 15 only if both have it: the firmware would send at a rate the chip does not know");
            kept += (told >> 3 & 15) != 0;
        }
    need(kept, "MCS 15 with a chip that has it");
    printf("ath12k: 20 restarts leave one interface; MCS 15 named in %u of 256 pairs of router and chip\n", kept);
    return 0;
}
