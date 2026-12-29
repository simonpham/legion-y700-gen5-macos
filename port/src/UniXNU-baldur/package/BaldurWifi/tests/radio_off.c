// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test (radio_off.py builds it): the radio is switched off right after a disconnect, or while a scan runs. Real are ath12k's mac.c, reg.c and wmi.c with
// our patches, and the module's runtime with its one thread; the firmware is the few functions below. In logs 18, 19, 23 and 24 the job that tells the firmware
// its channels waited for a country scan nobody had started, "radio off" ran inside that wait, wanted to cancel the job it ran in, and the core stopped for good.
#ifdef SERVICES                                 // a second object: what is private to wmi.c
#include "wmi.c"
void test_services(struct ath12k_base *ab, const u32 *bits)
{
    ab->wmi_ab.ab = ab;
    ab->wmi_ab.wmi[0].wmi_ab = &ab->wmi_ab;
    ath12k_wmi_service_bitmap_copy(&ab->wmi_ab.wmi[0], bits);
}
// The priority the firmware reads in the command that starts a scan (0 is VERY_LOW).
static struct sk_buff command;                  // one at a time, never freed
struct sk_buff *ath12k_htc_alloc_skb(struct ath12k_base *ab, int size)
{
    static u8 bytes[4096] __aligned(16);
    if (size > (int)sizeof(bytes)) return NULL;
    memset(&command, 0, sizeof(command));
    command.head = command.data = command.tail = bytes;
    command.end = bytes + sizeof(bytes);
    return &command;
}
int ath12k_htc_send(struct ath12k_htc *htc, enum ath12k_htc_ep_id eid, struct sk_buff *packet) { return 0; }
u32 test_scan_priority(struct ath12k *ar, enum wmi_scan_priority wanted, enum ath12k_11d_state country)
{
    static struct ath12k_wmi_scan_req_arg arg;
    ath12k_wmi_start_scan_init(ar, &arg);
    if (wanted) arg.scan_priority = wanted;
    ar->wmi = &ar->ab->wmi_ab.wmi[0], ar->ab->wmi_ab.max_msg_len[0] = 2048, ar->state_11d = country;
    if (ath12k_wmi_send_scan_start_cmd(ar, &arg)) return ~0u;
    const u32 priority = le32_to_cpu(((struct wmi_start_scan_cmd *)(command.data + sizeof(struct wmi_cmd_hdr)))->scan_priority);
    return priority;
}
#else
#include "mac.c"
#include <stdio.h>
#include <stdlib.h>
#include "lx_plat.h"

void test_services(struct ath12k_base *ab, const u32 *bits);
u32 test_scan_priority(struct ath12k *ar, enum wmi_scan_priority wanted, enum ath12k_11d_state country);
static u64 ms;
static unsigned lists_sent;                     // to the firmware
static u64 list_sent_at;
static u64 stop_at;                             // 0: not wanted
static bool stopped;
static struct ath12k *radio;
static struct ath12k_hw *group;

static u64 now(void) { return ms; }
static void rest(unsigned n) { ms += n; }
static void poll(void);
static void say(int level, const char *text) { if (level <= 4) printf("  [%d] %s\n", level, text); }
static void halt(void) { printf("FAILED: the core stopped for good at %llu ms\n", ms); exit(1); }
static void *take(size_t n) { return malloc(n); }
static void give(void *p) { free(p); }
static const struct lx_platform platform = { .now_ms = now, .sleep_ms = rest, .poll = poll, .log = say, .halt = halt, .alloc = take, .free = give };

int ath12k_wmi_send_scan_chan_list_cmd(struct ath12k *ar, struct ath12k_wmi_scan_chan_list_arg *arg)
{
    if (ar->scan.state == ATH12K_SCAN_RUNNING) { printf("FAILED: the channels change under a running scan\n"); exit(1); }
    lists_sent += arg->nallchans == 2;
    list_sent_at = ms;
    return 0;
}
void __ath12k_dbg(struct ath12k_base *ab, enum ath12k_debug_mask mask, const char *fmt, ...) {}
void __ath12k_warn(struct device *dev, const char *fmt, ...) {}
void ath12k_err(struct ath12k_base *ab, const char *fmt, ...) {}
static struct wiphy_work *due;
static struct work_struct due_work;
static void run_due(struct work_struct *work) { struct wiphy_work *what = due; due = NULL; if (what) what->func(group->hw->wiphy, what); }
void wiphy_work_queue(struct wiphy *wiphy, struct wiphy_work *work) { due = work; queue_work(system_wq, &due_work); }
void wiphy_work_cancel(struct wiphy *wiphy, struct wiphy_work *work) { if (due == work) due = NULL; }
void ieee80211_scan_completed(struct ieee80211_hw *hw, struct cfg80211_scan_info *info) {}
int nw_awdl_bridge_is_active(void) { return 0; }

// macOS's request comes from another thread, and the core takes it as a job of its own whenever its one thread comes by: also in the middle of a wait.
static void off(struct work_struct *work) { ath12k_mac_stop(radio); stopped = true; }
static struct work_struct off_work;
static void poll(void)
{
    if (stop_at && ms >= stop_at) stop_at = 0, queue_work(system_wq, &off_work);
}
static void run(u64 until)
{
    while (ms < until)
        if (!lx_pump()) lx_idle(1);
}
static void need(bool good, const char *what) { if (!good) { printf("FAILED: %s\n", what); exit(1); } }

int main(void)
{
    lx_plat = &platform;
    struct ath12k_base *ab = calloc(1, sizeof *ab + 4096);
    struct ath12k_hw *ah = group = calloc(1, sizeof *ah + sizeof(struct ath12k));
    struct ath12k *ar = radio = &ah->radio[0];
    struct ieee80211_hw *hw = calloc(1, sizeof *hw);
    struct ath12k_hw_params *params = calloc(1, sizeof *params);
    struct ath12k_pdev *pdev = &ab->pdevs[0];
    static struct ieee80211_channel channels[2] = {{ .band = NL80211_BAND_5GHZ, .center_freq = 5180 }, { .band = NL80211_BAND_5GHZ, .center_freq = 5600 }};
    static struct ieee80211_supported_band band = { .channels = channels, .n_channels = 2, .band = NL80211_BAND_5GHZ };
    hw->wiphy = calloc(1, sizeof *hw->wiphy + 4096);
    hw->wiphy->bands[NL80211_BAND_5GHZ] = &band;
    hw->priv = ah;
    ah->hw = hw, ah->num_radio = 1, ah->state = ATH12K_HW_STATE_ON;
    ab->hw_params = params, ab->num_radios = 1, pdev->ar = ar;
    ar->ab = ab, ar->ah = ah, ar->pdev = pdev;
    ar->mac.sbands[NL80211_BAND_5GHZ].channels = channels;
    ar->freq_range.start_freq = MHZ_TO_KHZ(5000), ar->freq_range.end_freq = MHZ_TO_KHZ(5900);
    ab->workqueue = create_singlethread_workqueue("ath12k_wq");
    INIT_LIST_HEAD(&ar->arvifs);
    INIT_LIST_HEAD(&ar->regd_channel_update_queue);
    INIT_LIST_HEAD(&ar->dp.ppdu_stats_info);
    init_completion(&ar->completed_11d_scan);
    init_completion(&ar->scan.completed);
    init_completion(&ar->regd_update_completed);
    INIT_DELAYED_WORK(&ar->scan.timeout, ath12k_scan_timeout_work);
    wiphy_work_init(&ar->scan.vdev_clean_wk, ath12k_scan_vdev_clean_work);
    INIT_WORK(&ar->regd_channel_update_work, ath12k_regd_update_chan_list_work);
    INIT_WORK(&ar->regd_update_work, ath12k_regd_update_work);
    INIT_WORK(&ab->rfkill_work, ath12k_regd_update_work);           // never queued here
    INIT_WORK(&ab->update_11d_work, ath12k_regd_update_work);
    INIT_WORK(&off_work, off);
    INIT_WORK(&due_work, run_due);
    ar->vdev_id_11d_scan = ATH12K_11D_INVALID_VDEV_ID;

    u32 bits[WMI_SERVICE_BM_SIZE];                                  // the firmware offers everything, four services to a word
    for (unsigned i = 0; i < WMI_SERVICE_BM_SIZE; ++i) bits[i] = 0xffffffff;
    test_services(ab, bits);
    need(test_bit(WMI_TLV_SERVICE_11D_OFFLOAD - 1, ab->wmi_ab.svc_map) && test_bit(WMI_TLV_SERVICE_11D_OFFLOAD + 1, ab->wmi_ab.svc_map), "the services beside it");

    struct ieee80211_vif *vif = calloc(1, sizeof *vif + sizeof(struct ath12k_vif));
    struct ath12k_vif *ahvif = ath12k_vif_to_ahvif(vif);
    ahvif->vif = vif, ahvif->vdev_type = WMI_VDEV_TYPE_STA, ahvif->vdev_subtype = WMI_VDEV_SUBTYPE_NONE;
    struct ath12k_link_vif *arvif = &ahvif->deflink;
    arvif->ar = ar, arvif->ahvif = ahvif, arvif->is_created = true;
    ahvif->link[0] = arvif;
    struct ieee80211_chanctx_conf ctx = {};

    // 1. A disconnect, new channel rules with it: the firmware has them at once.
    arvif->is_started = true;
    ath12k_mac_op_unassign_vif_chanctx(hw, vif, &vif->bss_conf, &ctx);
    u64 from = ms;
    need(!ath12k_reg_update_chan_list(ar, true), "the list");
    // 2. And off 80 ms later, as at every restart and from the menu.
    stop_at = from + 80;
    run(from + 200);
    need(stopped && lists_sent == 1 && list_sent_at < from + 20, "off after a disconnect");

    // 3. Off while a scan runs and new rules wait for its end.
    stopped = false, lists_sent = 0;
    ar->scan.state = ATH12K_SCAN_RUNNING;
    reinit_completion(&ar->scan.completed);
    need(!ath12k_reg_update_chan_list(ar, true), "the list");
    stop_at = ms + 50;
    run(ms + 150);
    need(stopped && !lists_sent && list_empty(&ar->regd_channel_update_queue), "off during a scan");
    ath12k_mac_scan_finish(ar);
    run(ms + 100);
    need(ar->scan.state == ATH12K_SCAN_IDLE && !lists_sent, "nothing is left of it");

    // 4. A scan that ends by itself: the rules follow, all of them, once each.
    ar->scan.state = ATH12K_SCAN_RUNNING;
    reinit_completion(&ar->scan.completed);
    need(!ath12k_reg_update_chan_list(ar, true) && !ath12k_reg_update_chan_list(ar, true), "the lists");
    run(ms + 3000);
    need(!lists_sent, "not under the scan");
    ath12k_mac_scan_finish(ar);
    from = ms;
    run(ms + 100);
    need(lists_sent == 2 && list_sent_at < from + 20 && list_empty(&ar->regd_channel_update_queue), "the rules follow the scan");
    // 5. The priority of a scan is in the command (ath12k/0017).
    need(test_scan_priority(ar, 0, ATH12K_11D_IDLE) == WMI_SCAN_PRIORITY_LOW, "a scan is LOW");
    need(test_scan_priority(ar, WMI_SCAN_PRIORITY_HIGH, ATH12K_11D_IDLE) == WMI_SCAN_PRIORITY_HIGH, "a visit for AirDrop is HIGH");
    need(test_scan_priority(ar, 0, ATH12K_11D_PREPARING) == WMI_SCAN_PRIORITY_MEDIUM, "a scan before the country is known is MEDIUM");
    printf("radio off after a disconnect and during a scan, and a scan's priority: all good\n");
    return 0;
}
#endif
