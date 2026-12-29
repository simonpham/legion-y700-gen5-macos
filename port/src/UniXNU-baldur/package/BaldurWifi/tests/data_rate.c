// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test (radio_off.py builds it): the command that sends a data packet of AirDrop, as the firmware reads it, from ath12k's real wmi.c with our patches.
// Without a rate in it the firmware sends at 6 Mbit/s, and a file's packets rarely arrive (ath12k/0019).
#include "wmi.c"
#include <stdio.h>
#include <stdlib.h>
#include "lx_plat.h"

static u64 now(void) { return 1; }
static void rest(unsigned n) {}
static const struct lx_platform platform = { .now_ms = now, .sleep_ms = rest };
static struct sk_buff command;
static u8 bytes[4096] __aligned(16);
static unsigned rate, tries, length;
unsigned nw_awdl_data_rate(void) { return rate; }
unsigned nw_awdl_data_tries(void) { return tries; }
void nw_awdl_mon_dbg(u32 idx, u32 val) {}
struct sk_buff *ath12k_htc_alloc_skb(struct ath12k_base *ab, int size)
{
    memset(&command, 0, sizeof(command));
    memset(bytes, 0xee, sizeof(bytes));
    command.head = command.data = command.tail = bytes;
    command.end = bytes + size;                 // no byte more than was asked for
    return &command;
}
int ath12k_htc_send(struct ath12k_htc *htc, enum ath12k_htc_ep_id eid, struct sk_buff *packet) { length = packet->len - sizeof(struct wmi_cmd_hdr); return 0; }
static void need(bool good, const char *what) { if (!good) { printf("FAILED: %s\n", what); exit(1); } }

// The words behind the packet, or NULL. A walk through the command from block to block, as the firmware does it.
static const u32 *words(u32 want_id)
{
    const u8 *at = command.data + sizeof(struct wmi_cmd_hdr), *end = at + length;
    need(le32_get_bits(((struct wmi_cmd_hdr *)command.data)->cmd_id, WMI_CMD_HDR_CMD_ID) == want_id, "the command's number");
    const struct wmi_mgmt_send_cmd *cmd = (const void *)at;
    const u32 *found = NULL;
    for (unsigned n = 0; at < end; ++n) {
        const struct wmi_tlv *block = (const void *)at;
        const u32 tag = le32_get_bits(block->header, WMI_TLV_TAG), len = le32_get_bits(block->header, WMI_TLV_LEN);
        need(at + sizeof(*block) + len <= end, "a block ends inside the command");
        if (n == 1) need(tag == WMI_TAG_ARRAY_BYTE && len == 64 && block->value[0] == 0x88, "the packet's beginning is the second block");
        if (n == 2) { need(tag == WMI_TAG_TX_SEND_PARAMS && len == 8, "the rate is the third block"); found = (const u32 *)block->value; }
        need(n < 3, "no more than three blocks");
        at += sizeof(*block) + len;
    }
    need(!!found == (le32_to_cpu(cmd->tx_params_valid) == 1), "the command says whether a rate follows");
    return found;
}

int main(void)
{
    lx_plat = &platform;
    struct ath12k_base *ab = calloc(1, sizeof *ab + 4096);
    struct ath12k *ar = calloc(1, sizeof *ar);
    struct ieee80211_vif *vif = calloc(1, sizeof *vif + sizeof(struct ath12k_vif));
    struct ath12k_vif *ahvif = ath12k_vif_to_ahvif(vif);
    struct ath12k_link_vif *arvif = &ahvif->deflink;
    static struct ath12k_hw_params params;
    static u8 packet[1540] __aligned(4);
    struct sk_buff frame = {.head = packet, .data = packet, .len = sizeof(packet)};
    ab->hw_params = &params, ab->wmi_ab.ab = ab, ab->wmi_ab.wmi[0].wmi_ab = &ab->wmi_ab, ab->wmi_ab.max_msg_len[0] = 2048;
    ar->ab = ab, ar->wmi = &ab->wmi_ab.wmi[0];
    ahvif->vif = vif, arvif->ar = ar, arvif->ahvif = ahvif, arvif->vdev_id = 1;
    vif->type = NL80211_IFTYPE_P2P_DEVICE;
    set_bit(WMI_TLV_SERVICE_OFFCHAN_TX_WMI, ab->wmi_ab.svc_map);
    packet[0] = 0x88, packet[4] = 0x02;         // data for one receiver
    init_waitqueue_head(&ab->wmi_ab.tx_credits_wq);

    need(!ath12k_wmi_mgmt_send(arvif, 7, &frame) && !words(WMI_OFFCHAN_DATA_TX_SEND_CMDID), "no rate asked: the command as before");
    static const struct { unsigned mbps, bit; } rates[] = {{6, 4}, {9, 5}, {12, 6}, {18, 7}, {24, 8}, {36, 9}, {48, 10}, {54, 11}};
    for (unsigned i = 0; i < ARRAY_SIZE(rates); ++i) {
        rate = rates[i].mbps, tries = i;
        need(!ath12k_wmi_mgmt_send(arvif, 7, &frame), "it is sent");
        const u32 *w = words(WMI_OFFCHAN_DATA_TX_SEND_CMDID);
        need(w && (w[0] >> 8 & 0xfff) == 1u << rates[i].bit && (w[0] & 0xff) == 0, "this rate and no other, the power left alone");
        need((w[0] >> 20 & 0xff) == 1 && w[0] >> 28 == i, "one stream, so many tries");
        need((w[1] & 0xff) == 0 && (w[1] >> 8 & 0x7f) == 4 && (w[1] >> 15 & 0x1f) == 1 && w[1] >> 20 == 1, "20 MHz, OFDM, data");
    }
    rate = 11;
    need(!ath12k_wmi_mgmt_send(arvif, 7, &frame) && !words(WMI_OFFCHAN_DATA_TX_SEND_CMDID), "a rate that does not exist: left to the firmware");
    rate = 24, packet[4] = 0xff;
    need(!ath12k_wmi_mgmt_send(arvif, 7, &frame) && !words(WMI_MGMT_TX_SEND_CMDID), "a packet for everybody keeps the lowest rate");
    packet[0] = 0xd0, packet[4] = 0x02;
    need(!ath12k_wmi_mgmt_send(arvif, 7, &frame), "sent");
    need(((struct wmi_mgmt_send_cmd *)(command.data + sizeof(struct wmi_cmd_hdr)))->tx_params_valid == 0, "and so does everything that is not data");
    puts("AirDrop's data carries its rate");
    return 0;
}
