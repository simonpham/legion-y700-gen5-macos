# SPDX-License-Identifier: BSD-2-Clause-Patent
"""core_runtime.py MODULE OUT: the core's own runtime test (tests/mainline_runtime_test.c: Linux's cfg80211 and mac80211 on a simulated radio) with the
patches of core/ applied, and what they add: the station's power save (0004), lost AirDrop packets sent again (0005), devices
that stay while nobody listens (0006), rest without a network (0007), the announced slots kept while AirDrop is in use (0010), slots from their
beginning and a search that finds a device on a radio that needs time to change channels (0012), a leader that stays at the border of
what is near (0021, awdl_leader.c), received frames with several packets (0022). Neither the checkout nor its out/ is written to."""
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

module, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
patches = Path(__file__).resolve().parents[1] / 'core'
stage = out / 'stage'
shutil.rmtree(stage, ignore_errors=True)
stage.mkdir(parents=True)
for name in ('src', 'shim', 'tests'):
    shutil.copytree(module / name, stage / name)
for name in patches.joinpath('series').read_text().split('\n'):
    if name.endswith('.patch'):
        subprocess.run(['git', 'apply', '-p1', str(patches / name)], cwd=stage, check=True, env={**os.environ, 'GIT_CEILING_DIRECTORIES': str(out)})

test = stage / 'tests/mainline_runtime_test.c'
text = test.read_text()
for old, new in (
    # the last byte of each unicast data packet, in the order the radio got them
    ('static void tx(struct ieee80211_hw *hw, struct ieee80211_tx_control *control, struct sk_buff *skb) {\n  (void)control;\n',
     'void nw_wifi_awdl_resend(int on); static void lost_packets_sent_again(void); static void packets_in_one_frame(void);\n'
     'static u8 data_order[64]; static unsigned data_count;\n'
     'static void tx(struct ieee80211_hw *hw, struct ieee80211_tx_control *control, struct sk_buff *skb) {\n  (void)control;\n'
     '  if (skb && skb->len > 24 && (skb->data[0] & 0x0c) == 0x08 && !(skb->data[4] & 1)) data_order[data_count++ % 64u] = skb->data[skb->len - 1];\n'),
    # 0006: time without a single visit tells nothing about a device; only after 30 s is it gone all the same
    ('  ticks += 5500u;\n  if (hw_roc_running) simulate_hw_roc_expire();\n', '  ticks += 30000u;\n  if (hw_roc_running) simulate_hw_roc_expire();\n'),
    # what ath12k says of itself
    ('ieee80211_hw_set(expected_hw, HAS_RATE_CONTROL);', 'ieee80211_hw_set(expected_hw, HAS_RATE_CONTROL); ieee80211_hw_set(expected_hw, SUPPORTS_PS); '
     'ieee80211_hw_set(expected_hw, SUPPORTS_DYNAMIC_PS);'),
    ('int main(void) {\n', '''#include "mac80211/ieee80211_i.h"
static void power_save_kept(struct net_device *dev) {
  struct wireless_dev *wdev = dev->ieee80211_ptr; struct ieee80211_if_managed *mac = &IEEE80211_DEV_TO_SUB_IF(dev)->u.mgd;
  /* Off until somebody asks. The asking thread changes nothing itself: the worker does. */
  assert(!wdev->ps && !mac->powersave && !netif_running(dev));    /* the tests before this one left the interface closed */
  nw_wifi_power_save(1); assert(!wdev->ps); nw_mainline_run(); assert(wdev->ps && mac->powersave);
  nw_wifi_power_save(0); nw_wifi_power_save(1); nw_mainline_run(); assert(wdev->ps && mac->powersave);
  /* It outlives a new join (the interface closes and opens) and the radio's off and on; a wish while it is off is kept. */
  mac->powersave = false; rtnl_lock(); assert(!dev_open(dev, NULL)); rtnl_unlock(); assert(wdev->ps && mac->powersave);
  nw_wifi_power(0); nw_mainline_run(); assert(!netif_running(dev));
  nw_wifi_power(1); nw_mainline_run(); assert(netif_running(dev) && wdev->ps && mac->powersave);
  nw_wifi_power(0); nw_mainline_run(); nw_wifi_power_save(0); nw_mainline_run();
  nw_wifi_power(1); nw_mainline_run(); assert(!wdev->ps && !mac->powersave);
  puts("power save: off by default, by the worker, kept over a join and the radio's off and on");
}
/* 0028: what macOS is told of the connection comes from what mac80211 agreed with the network, and follows it. */
static void link_kind_told(struct net_device *dev) {
  static const struct { int width, mode; unsigned freq, says_width, says_standard; } cases[] = {
    {NL80211_CHAN_WIDTH_20_NOHT, IEEE80211_CONN_MODE_LEGACY, 2437, 1, 3}, {NL80211_CHAN_WIDTH_20_NOHT, IEEE80211_CONN_MODE_LEGACY, 5180, 1, 1},
    {NL80211_CHAN_WIDTH_40, IEEE80211_CONN_MODE_HT, 2437, 2, 4}, {NL80211_CHAN_WIDTH_80, IEEE80211_CONN_MODE_VHT, 5180, 3, 5},
    {NL80211_CHAN_WIDTH_160, IEEE80211_CONN_MODE_HE, 5180, 4, 6}, {NL80211_CHAN_WIDTH_320, IEEE80211_CONN_MODE_EHT, 5975, 5, 7}};
  void nw_wifi_link_kind(unsigned *, unsigned *); static struct ieee80211_channel channel; unsigned standard, width;
  struct ieee80211_sub_if_data *sdata = IEEE80211_DEV_TO_SUB_IF(dev);
  const struct cfg80211_chan_def before = sdata->vif.bss_conf.chanreq.oper; const int mode = sdata->deflink.u.mgd.conn.mode;
  const struct nw_wifi_status kept = status; const u8 other[ETH_ALEN] = {2, 9, 9, 9, 9, 9};
  nw_wifi_link_kind(&standard, &width); assert(!standard && !width);
  sdata->vif.bss_conf.chanreq.oper.chan = &channel;
  for (unsigned i = 0; i < ARRAY_SIZE(cases); i++) {
    status.state = NW_STA_UP; status.freq_mhz = cases[i].freq;
    sdata->vif.bss_conf.chanreq.oper.width = cases[i].width; sdata->deflink.u.mgd.conn.mode = cases[i].mode;
    nw_mainline_rate_update(other, 60);          /* another network's report changes nothing */
    nw_wifi_link_kind(&standard, &width); assert(!i ? !standard && !width : standard == cases[i - 1].says_standard);
    nw_mainline_rate_update(status.bssid, 60);
    nw_wifi_link_kind(&standard, &width); assert(standard == cases[i].says_standard && width == cases[i].says_width);
  }
  lx_shared_spin_lock(&boundary_lock); clear_connection(NW_STA_IDLE); lx_shared_spin_unlock(&boundary_lock);
  nw_wifi_link_kind(&standard, &width); assert(!standard && !width);
  status = kept; sdata->vif.bss_conf.chanreq.oper = before; sdata->deflink.u.mgd.conn.mode = mode;
  puts("the connection: width and standard as agreed with the network, nothing without one");
}
/* last_tx_frame is a unicast AirDrop packet the radio has just taken. */
static void lost_packets_sent_again(void) {
  enum { SEQ = 24 + 8 + 2, BODY = 24 + 8 + 8 };
  static u8 sent[4][NW_AWDL_MAX_FRAME_LEN]; const size_t len = last_tx_len; unsigned frames = tx_frames;
  assert(len == BODY + 46u); memcpy(sent[0], last_tx_frame, len);
#define ANSWER(status, frame) (nw_awdl_mgmt_tx_compl_hook(status, frame, len), nw_mainline_run(), tx_frames - frames)
/* The radio takes three at a time: the ones before are through. */
#define ALL_THROUGH() do { for (unsigned i = 0; i < 16u; i++) nw_awdl_mgmt_tx_compl_hook(0u, NULL, 0u); } while (0)
#define TAKEN() (memcpy(sent[0], last_tx_frame, len), frames = tx_frames)
  ALL_THROUGH();
  nw_wifi_awdl_resend(1);
  /* Never sent: the same packet once more, under a new number. A second answer for the old number does nothing. */
  assert(ANSWER(1u, sent[0]) == 1u && last_tx_len == len && !memcmp(last_tx_frame + 4, sent[0] + 4, 6) && !memcmp(last_tx_frame + BODY - 2, sent[0] + BODY - 2, 48u));
  assert(memcmp(last_tx_frame + SEQ, sent[0] + SEQ, 2)); frames = tx_frames; assert(ANSWER(1u, sent[0]) == 0u);
  /* No answer, and unsent again: 4 tries in all, then it is macOS's. */
  TAKEN(); assert(ANSWER(3u, sent[0]) == 1u); TAKEN(); assert(ANSWER(1u, sent[0]) == 1u); TAKEN(); assert(ANSWER(1u, sent[0]) == 0u);
  u8 eth[60] = {0x46, 0x34, 0xad, 0, 0, 1}; eth[12] = 0x86; eth[13] = 0xdd;
  /* Arrived: nothing. */
  assert(!nw_wifi_awdl_tx(eth, sizeof(eth))); nw_mainline_run(); TAKEN(); assert(ANSWER(0u, sent[0]) == 0u);
  /* Two come back while two newer ones wait: the old ones go first, in their order. */
  for (u8 i = 0; i < 2; i++) { eth[59] = 0xa0 + i; assert(!nw_wifi_awdl_tx(eth, sizeof(eth))); nw_mainline_run(); memcpy(sent[i], last_tx_frame, len); }
  for (u8 i = 2; i < 4; i++) { eth[59] = 0xa0 + i; assert(!nw_wifi_awdl_tx(eth, sizeof(eth))); }
  nw_awdl_mgmt_tx_compl_hook(1u, sent[0], len); nw_awdl_mgmt_tx_compl_hook(1u, sent[1], len);
  const unsigned from = data_count; nw_mainline_run();
  while (data_count < from + 4u) { const unsigned n = data_count; nw_awdl_mgmt_tx_compl_hook(0u, last_tx_frame, len); nw_mainline_run(); assert(data_count > n); }
  for (u8 i = 0; i < 4; i++) assert(data_order[(from + i) % 64u] == 0xa0 + i);
  /* A TCP segment that macOS has queued again itself meanwhile goes out once. */
  ALL_THROUGH();
  static u8 tcp[14 + 40 + 20 + 4], once[NW_AWDL_MAX_FRAME_LEN]; memcpy(tcp, eth, 14); tcp[14] = 0x60; tcp[14 + 5] = 24; tcp[14 + 6] = 6; tcp[14 + 40 + 12] = 0x50;
  assert(!nw_wifi_awdl_tx(tcp, sizeof(tcp))); nw_mainline_run(); const size_t tcp_len = last_tx_len; memcpy(once, last_tx_frame, tcp_len); frames = tx_frames;
  assert(tcp_len == len + sizeof(tcp) - sizeof(eth) && !nw_wifi_awdl_tx(tcp, sizeof(tcp)));
  nw_awdl_mgmt_tx_compl_hook(1u, once, tcp_len); nw_mainline_run(); assert(tx_frames == frames + 1u);
  /* Too old: what macOS queued 700 ms ago is not sent again. */
  ALL_THROUGH();
  eth[59] = 0xb0; assert(!nw_wifi_awdl_tx(eth, sizeof(eth))); nw_mainline_run(); TAKEN(); assert(last_tx_frame[len - 1] == 0xb0);
  ticks += 700u; nw_awdl_mgmt_tx_compl_hook(1u, sent[0], len); ticks -= 700u; nw_mainline_run(); assert(tx_frames == frames);
  /* Off: as before. */
  nw_wifi_awdl_resend(0);
  eth[59] = 0xc0; assert(!nw_wifi_awdl_tx(eth, sizeof(eth))); nw_mainline_run(); TAKEN(); assert(last_tx_frame[len - 1] == 0xc0);
  assert(ANSWER(1u, sent[0]) == 0u);
  puts("AirDrop: lost packets are sent again, in order, 4 tries and 700 ms at most; off: left to macOS");
}
/* A frame with N packets for us, as IEEE 802.11 (9.3.2.2) writes it down, each filled up to four bytes, but not the last. Its length. */
static size_t several(u8 *f, const u8 *self, const u8 *from, unsigned number, unsigned n, const unsigned *sizes) {
  static const u8 head[2] = {0x88, 0}, bssid[6] = {0, 0x25, 0, 0xff, 0x94, 0x73}, apple[8] = {0xaa, 0xaa, 3, 0, 0x17, 0xf2, 8, 0}; size_t at = 26;
  memset(f, 0, 26); memcpy(f, head, 2); memcpy(f + 4, self, 6); memcpy(f + 10, from, 6); memcpy(f + 16, bssid, 6); f[22] = (u8)(number << 4); f[23] = (u8)(number >> 4); f[24] = 0x80;
  for (unsigned i = 0; i < n; i++) {
    while ((at - 26) % 4) f[at++] = 0;
    memcpy(f + at, self, 6); memcpy(f + at + 6, from, 6); f[at + 12] = (u8)((16 + sizes[i]) >> 8); f[at + 13] = (u8)(16 + sizes[i]); at += 14;
    memcpy(f + at, apple, 8); f[at + 8] = 3; f[at + 9] = 4; f[at + 10] = (u8)i; f[at + 11] = f[at + 12] = f[at + 13] = 0; f[at + 14] = 0x86; f[at + 15] = 0xdd; at += 16;
    memset(f + at, (int)(0x40 + i), sizes[i]); at += sizes[i];
  }
  return at;
}
static void packets_in_one_frame(void) {
  static u8 f[4096]; const u8 from[6] = {0x46, 0x34, 0xad, 0, 0, 1}, all[6] = {0x33, 0x33, 0, 0, 0, 0xfb}; u8 self[6], eth[60] = {0}; const unsigned sizes[4] = {41, 42, 43, 1400};
  struct nw_wifi_awdl_status before, after;
#define TAKEN_OR(frame, len, ours) (nw_wifi_awdl_status_get(&before), assert(nw_awdl_data_rx_hook(frame, len, 5745u, -40) == (ours)), nw_mainline_run(), nw_wifi_awdl_status_get(&after), after.rx_data - before.rx_data)
#define TAKEN(frame, len) TAKEN_OR(frame, len, 1)
  memcpy(eth, all, 6); eth[12] = 0x86; eth[13] = 0xdd; ALL_THROUGH(); assert(!nw_wifi_awdl_tx(eth, sizeof eth)); nw_mainline_run(); memcpy(self, last_tx_frame + 10, 6);     /* our own address */
  size_t len = several(f, self, from, 100, 4, sizes); assert(TAKEN(f, len) == 4u);
  len = several(f, self, from, 101, 1, sizes); assert(TAKEN(f, len) == 1u);
  /* The chip hands on one packet out of such a frame with the mark still in the header: it is one packet. */
  len = several(f, self, from, 102, 1, sizes); memmove(f + 26, f + 40, len - 40); assert(TAKEN(f, len - 14) == 1u);
  /* Cut short anywhere, or with a length beyond the end: nothing behind the frame is read (the sanitizer watches), and what is whole arrives.
   * Too short for the first packet's sign of AirDrop: not ours. */
  for (size_t cut = 24; cut < 260; cut++) { len = several(f, self, from, (unsigned)(200 + cut), 4, sizes); u8 *part = malloc(cut); memcpy(part, f, cut); assert(TAKEN_OR(part, cut, cut >= 26 + 14 + 8) == (cut >= 26 + 71 ? 1u : 0u) + (cut >= 98 + 72 ? 1u : 0u) + (cut >= 170 + 73 ? 1u : 0u)); free(part); }
  printf("AirDrop: a received frame with four packets brings four, cut short what is whole\\n");
}
/* Time passes with visits as the radio makes them, until the one device is gone. What was listened to it is counted here, apart from the driver. */
static unsigned until_gone(bool busy, unsigned heard_every, unsigned most, const u8 *psf, size_t len, unsigned *listened) {
  const u64 from = ticks; u64 began = ticks; unsigned starts = hw_roc_starts; bool on = false; struct nw_wifi_awdl_status st; *listened = 0;
  assert(nw_awdl_mgmt_rx_hook(psf, len, 5745u, -40, ticks * 1000ULL) == 1); nw_mainline_run(); nw_wifi_awdl_status_get(&st); assert(st.peer_count == 1u);
  for (; ticks - from < most;) {
    ticks += 4u;
    if (busy && !(ticks % 200u)) nw_wifi_stats.frames += 6u;
    if (hw_roc_running && starts == hw_roc_starts && ticks - began >= hw_roc_last_duration) simulate_hw_roc_expire();
    if (on && (!hw_roc_running || starts != hw_roc_starts)) { *listened += (unsigned)(ticks - began); on = false; } /* over, or cut short by the driver */
    if (hw_roc_running && !on) { starts = hw_roc_starts; began = ticks; on = true; }
    if (heard_every && !((ticks - from) % heard_every)) assert(nw_awdl_mgmt_rx_hook(psf, len, 5745u, -40, ticks * 1000ULL) == 1);
    nw_mainline_run(); nw_wifi_awdl_status_get(&st);
    if (!st.peer_count) break;
  }
  return (unsigned)(ticks - from);
}
static void silence_counts_while_listening(struct net_device *dev) {
  (void)dev; static u8 psf[NW_AWDL_MAX_FRAME_LEN]; size_t len = 0; unsigned heard, after; struct nw_awdl_proto phone;
  hw_roc_running = false; ticks = (ticks + 3u) & ~3ull; authorized_fixture();
  lx_shared_spin_lock(&boundary_lock); status.freq_mhz = 5180u; lx_shared_spin_unlock(&boundary_lock);
  assert(!nw_wifi_awdl_configure(1, NW_AWDL_OPER_MODE_AUTO, NULL)); nw_mainline_run();
  const u8 mac[6] = {2, 0xaa, 0xbb, 0xcc, 0xdd, 0x31};
  assert(!nw_awdl_proto_init(&phone, mac, ticks)); nw_awdl_proto_set_country(&phone, "CN"); nw_awdl_proto_set_enabled(&phone, true, NW_AWDL_OPER_MODE_AUTO, ticks);
  assert(!nw_awdl_proto_build_psf(&phone, ticks * 1000ULL, psf, sizeof(psf), &len));
  /* The network in use: 5 s of silence are a few visits only. Gone after 600 ms of listening. */
  after = until_gone(true, 0u, 60000u, psf, len, &heard); printf("AirDrop beside a busy network: a silent device is gone after %u ms, %u of them listened\\n", after, heard);
  assert(after > 8000u && after <= 30010u && (heard >= 600u || after >= 30000u));
  /* Heard every 12 s it stays. */
  after = until_gone(true, 12000u, 60000u, psf, len, &heard); assert(after == 60000u);
  /* The network at rest: the visits are many, and it is as before. */
  ticks += 5000u; nw_mainline_run(); after = until_gone(false, 0u, 60000u, psf, len, &heard);
  printf("AirDrop beside a quiet network: after %u ms, %u of them listened\\n", after, heard); assert(after >= 5000u && after <= 9000u);
  if (hw_roc_running) simulate_hw_roc_expire();
  /* On AirDrop's own channel the radio always listens. */
  lx_shared_spin_lock(&boundary_lock); status.freq_mhz = 5745u; lx_shared_spin_unlock(&boundary_lock); nw_mainline_run();
  after = until_gone(true, 0u, 60000u, psf, len, &heard); assert(after >= 5000u && after <= 5010u);
  if (hw_roc_running) simulate_hw_roc_expire();
  assert(!nw_wifi_awdl_configure(0, NW_AWDL_OPER_MODE_OFF, NULL)); nw_mainline_run(); nw_wifi_disconnect(); nw_mainline_run();
}
/* 20 rounds of 16 slots beside a network in use: how often the radio was away on 5745 MHz, and for how much of the announced slots (0, 2 and 10: 3 * 65.5 ms a round). */
static unsigned slots_kept(bool peer, const u8 *psf, size_t len, unsigned *visits, unsigned *longest) {
  const u64 from = ticks; u64 began = ticks; unsigned starts = hw_roc_starts, away = 0; bool on = false; *visits = *longest = 0;
  while (ticks - from < 20u * 1048u) {
    ticks += 4u;
    if (!(ticks % 200u)) nw_wifi_stats.frames += 6u;
    if (peer && !((ticks - from) % 2000u)) assert(nw_awdl_mgmt_rx_hook(psf, len, 5745u, -40, ticks * 1000ULL) == 1);
    if (hw_roc_running && starts == hw_roc_starts && ticks - began >= hw_roc_last_duration) simulate_hw_roc_expire();
    if (on && (!hw_roc_running || starts != hw_roc_starts)) { const unsigned time = (unsigned)(ticks - began); away += time; if (time > *longest) *longest = time; on = false; }
    if (hw_roc_running && !on) { starts = hw_roc_starts; began = ticks; on = true; ++*visits; }
    nw_mainline_run();
  }
  return away * 100u / (20u * 3u * 65536u / 1000u);
}
void nw_wifi_awdl_keep_slots(int on);
static void announced_slots_are_kept(void) {
  static u8 psf[NW_AWDL_MAX_FRAME_LEN]; size_t len = 0; struct nw_awdl_proto phone; unsigned visits, longest, kept;
  static const u8 service[] = {0x02, 5, 0, 1, 'a', 'i', 'r', 0};
  static const u16 announced[16] = {5745, 0, 5745, 0, 0, 0, 0, 0, 2437, 0, 5745, 0, 0, 0, 0, 0};
  assert(!nw_wifi_awdl_set_chanseq(announced, 16u));
  hw_roc_running = false; ticks = (ticks + 3u) & ~3ull; authorized_fixture();
  lx_shared_spin_lock(&boundary_lock); status.freq_mhz = 5180u; lx_shared_spin_unlock(&boundary_lock);
  assert(!nw_wifi_awdl_configure(1, NW_AWDL_OPER_MODE_AUTO, NULL)); nw_mainline_run();
  const u8 mac[6] = {2, 0xaa, 0xbb, 0xcc, 0xdd, 0x32};
  assert(!nw_awdl_proto_init(&phone, mac, ticks)); nw_awdl_proto_set_country(&phone, "CN"); nw_awdl_proto_set_enabled(&phone, true, NW_AWDL_OPER_MODE_AUTO, ticks);
  assert(!nw_awdl_proto_build_psf(&phone, ticks * 1000ULL, psf, sizeof(psf), &len));
  for (unsigned step = 0; step < 8u; step++) {
    const bool keep = step & 1u, used = step & 2u, peer = step & 4u;
    nw_wifi_awdl_keep_slots(keep); assert(!nw_wifi_awdl_set_service_tlvs(used ? service : NULL, used ? sizeof(service) : 0u));
    ticks += 8000u; nw_mainline_run(); if (hw_roc_running) simulate_hw_roc_expire();   /* the 3 s after a new service are over */
    kept = slots_kept(peer, psf, len, &visits, &longest);
    printf("AirDrop %s, switch %s, %s: %u visits in 20 rounds, %u %% of the announced time, %u ms at most\\n", used ? "in use" : "unused", keep ? "on" : "off", peer ? "a device near" : "nobody near", visits, kept, longest);
    if (keep && used) assert(visits >= 57u && kept >= 75u && longest <= 68u); else assert(visits <= 50u && kept <= 60u);
    if (hw_roc_running) simulate_hw_roc_expire();
  }
  nw_wifi_awdl_keep_slots(0); assert(!nw_wifi_awdl_set_service_tlvs(NULL, 0u));
  assert(!nw_wifi_awdl_configure(0, NW_AWDL_OPER_MODE_OFF, NULL)); nw_mainline_run(); nw_wifi_disconnect(); nw_mainline_run();
}
/* A radio that needs time, as the real one does: from being asked for a channel to being there 12 to 40 ms, now and then 80. After a visit it stays on the
 * network's channel until 113 ms have passed, 78 after one to channel 6, with high priority, too (live61). The worker comes when it said it would
 * or when the radio has news. The other device keeps its own clock and is heard only while both are on 5745 MHz. */
int nw_awdl_visit_first(void); void nw_wifi_awdl_priority(int on); void nw_wifi_awdl_early(int on); void nw_wifi_awdl_search(int on); unsigned nw_awdl_bridge_next_wait_ms(unsigned maximum);
struct slow_radio { unsigned asked; u64 ready, home, back, worker; bool there; unsigned visits, on_air, wanted, both, away, promised, kept; u64 heard; const u16 *plan; u32 last; const u8 *talk; unsigned every, reach, out, through, slowest, fastest; struct nw_awdl_proto *stranger; unsigned strange; u64 comes; bool gone; };
void nw_wifi_awdl_rate(int mbps); unsigned nw_awdl_data_rate(void);
/* The other device answers what it hears: it is there, and the rate is not too fast for the distance (reach in Mbit/s, 0: any). */
static void slow_radio_answer(struct slow_radio *r, bool on) {
  const unsigned rate = nw_awdl_data_rate(); const bool data = last_tx_len > 24u && (last_tx_frame[0] & 0x0cu) == 8u && !(last_tx_frame[4] & 1u), heard = on && !r->gone && (!r->reach || rate <= r->reach);
  if (data) { r->out++; r->through += heard; if (rate > r->fastest) r->fastest = rate; if (!r->slowest || rate < r->slowest) r->slowest = rate; }
  nw_awdl_mgmt_tx_compl_hook(!data || heard ? 0u : 3u, data ? last_tx_frame : NULL, data ? last_tx_len : 0u);
}
static void slow_radio_run(struct slow_radio *r, struct nw_awdl_proto *phone, unsigned ms, bool until_heard) {
  static const unsigned way[] = {24, 12, 33, 18, 40, 24, 16, 28, 80, 20, 24, 30, 14}; static u8 psf[NW_AWDL_MAX_FRAME_LEN];
  const u64 end = ticks + ms;
  for (; ticks < end; ticks++) {
    if (!(ticks % 200u)) nw_wifi_stats.frames += 6u;
    if (r->there && (!hw_roc_running || r->asked != hw_roc_starts)) { r->there = false; r->back = ticks; }     /* the driver itself ended the visit */
    if (r->asked != hw_roc_starts) { r->asked = hw_roc_starts; r->there = false; r->ready = ticks + way[r->visits++ % 13u]; const u64 rest = r->back + (r->last == 2437u ? 78u : 113u); if (r->back && r->ready < rest) r->ready = rest; r->last = hw_roc_freq; }
    if (hw_roc_running && !r->there && ticks >= r->ready) { r->there = true; r->home = ticks + hw_roc_last_duration; nw_awdl_scan_event_hook(hw_roc_freq, 1, 0, 0); r->worker = ticks; }
    if (hw_roc_running && r->there && ticks >= r->home) { r->there = false; r->back = ticks; simulate_hw_roc_expire(); r->worker = ticks; }
    const bool on = hw_roc_running && r->there && hw_roc_freq == 5745u, slot = nw_awdl_proto_current_freq_mhz(phone, ticks) == 5745u;
    r->on_air += on; r->wanted += slot; r->both += on && slot; r->away += hw_roc_running;
    const bool ours = r->plan && r->plan[nw_awdl_proto_slot_at(phone, ticks * 1000ULL) % 16u] == 5745u; r->promised += ours; r->kept += on && ours;
    if (slot && ticks >= r->comes && !(ticks % 110u)) {                                                          /* it announces itself in its own slots only */
      size_t len = 0; assert(!nw_awdl_proto_build_psf(phone, ticks * 1000ULL, psf, sizeof(psf), &len));
      if (on) { assert(nw_awdl_mgmt_rx_hook(psf, len, 5745u, -40, ticks * 1000ULL) == 1); r->worker = ticks; if (!r->heard) r->heard = ticks; }
    }
    if (r->stranger && nw_awdl_proto_current_freq_mhz(r->stranger, ticks) == 5745u && ticks % 110u == 55u) { /* a neighbour's device: heard, too weak to follow */
      size_t len = 0; assert(!nw_awdl_proto_build_psf(r->stranger, ticks * 1000ULL, psf, sizeof(psf), &len));
      if (on) { assert(nw_awdl_mgmt_rx_hook(psf, len, 5745u, -89, ticks * 1000ULL) == 1); r->worker = ticks; r->strange++; }
    }
    if (until_heard && r->heard) return;
    if (r->talk && !(ticks % (r->every ? r->every : 150u))) { (void)nw_wifi_awdl_tx(r->talk, 14 + 40 + 20 + 600); r->worker = ticks; }
    if (ticks >= r->worker) { const unsigned sent = tx_frames; nw_mainline_run(); for (unsigned i = sent; r->talk && i != tx_frames; i++) slow_radio_answer(r, on); r->worker = ticks + nw_awdl_bridge_next_wait_ms(200u); }
  }
}
static void slots_from_their_beginning(void) {
  static const u8 service[] = {0x02, 5, 0, 1, 'a', 'i', 'r', 0}, mac[6] = {2, 0xaa, 0xbb, 0xcc, 0xdd, 0x33};
  static const u16 announced[16] = {5745, 5745, 5745, 0, 0, 0, 0, 0, 2437, 5745, 5745, 0, 0, 0, 0, 0};   /* what a Mac announced (m3-log57) */
  static const u16 american[16] = {5220, 0, 5220, 0, 0, 0, 0, 0, 2437, 0, 5745, 0, 0, 0, 0, 0};             /* a plan with both 5 GHz channels: the second one is searched, too */
  static const u16 own[16] = {5745, 0, 5745, 0, 0, 0, 0, 0, 2437, 0, 5745, 0, 0, 0, 0, 0};                  /* what we announce ourselves outside America */
  static const char *const what[] = {"as before", "early, searching", "the same with an American plan", "the same with high priority", "high priority, the Mac's plan", "high priority, our own plan"};
  struct nw_awdl_proto phone; unsigned kept[6], found[6], longest[6], promise = 0, visits = 0;
  hw_roc_running = false; mock_roc_defer_ready = true; authorized_fixture();
  lx_shared_spin_lock(&boundary_lock); status.freq_mhz = 5600u; lx_shared_spin_unlock(&boundary_lock);
  assert(!nw_wifi_awdl_set_chanseq(announced, 16u)); nw_wifi_awdl_keep_slots(1);
  for (unsigned with = 0; with < 6u; with++) {
    if (with == 2u) { assert(!nw_wifi_awdl_set_chanseq(american, 16u)); nw_awdl_bridge_notify_country("US"); }
    if (with == 4u) { assert(!nw_wifi_awdl_set_chanseq(announced, 16u)); nw_awdl_bridge_notify_country("VN"); }
    if (with == 5u) assert(!nw_wifi_awdl_set_chanseq(own, 16u));
    nw_wifi_awdl_priority(with > 2u);
    nw_wifi_awdl_early(with != 0u); nw_wifi_awdl_search(with != 0u); found[with] = longest[with] = 0;
    /* Devices that look for each other for the first time, 32 of them, each with a clock of its own. */
    for (unsigned n = 0; n < 32u; n++) {
      assert(!nw_wifi_awdl_configure(1, NW_AWDL_OPER_MODE_AUTO, NULL)); assert(!nw_wifi_awdl_set_service_tlvs(service, sizeof(service))); nw_mainline_run();
      assert(!nw_awdl_proto_init(&phone, mac, ticks - 33u * n)); nw_awdl_proto_set_country(&phone, "VN");
      nw_awdl_proto_set_enabled(&phone, true, NW_AWDL_OPER_MODE_AUTO, ticks - 33u * n);
      struct slow_radio r = {.asked = hw_roc_starts, .there = false}; const u64 from = ticks;
      if (hw_roc_running) { simulate_hw_roc_expire(); }
      slow_radio_run(&r, &phone, 30000u, true);
      const unsigned after = (unsigned)(ticks - from); found[with] += after; if (after > longest[with]) longest[with] = after;
      if (n == 31u) {                                                                      /* and then together: how much of the slots both are there for */
        struct slow_radio both = {.asked = hw_roc_starts - (hw_roc_running && !r.there), .there = r.there, .home = r.home, .ready = r.ready, .plan = own};
        slow_radio_run(&both, &phone, 4000u, false); both.wanted = both.both = both.on_air = both.away = both.visits = both.promised = both.kept = 0; slow_radio_run(&both, &phone, 20u * 1048u, false);
        kept[with] = both.both * 100u / both.wanted; if (with == 5u) promise = both.kept * 100u / both.promised, visits = both.visits;
        printf("AirDrop, slow radio, %s: %u %% of the other's slots together, %u %% of the time away from the network, %u visits in 20 rounds\\n", what[with],
               kept[with], both.away * 100u / (20u * 1048u), both.visits);
      }
      if (hw_roc_running) simulate_hw_roc_expire();
      assert(!nw_wifi_awdl_configure(0, NW_AWDL_OPER_MODE_OFF, NULL)); nw_mainline_run(); if (hw_roc_running) simulate_hw_roc_expire();
    }
    printf("AirDrop, slow radio, %s: another device heard after %u ms, %u at most (32 devices)\\n", what[with], found[with] / 32u, longest[with]);
  }
  assert(kept[0] < 60u && kept[1] >= 80u && found[0] / 32u > 8000u && found[1] / 32u < 2500u && longest[1] < 8000u && found[2] / 32u < 6000u && longest[2] < 15000u);
  printf("AirDrop, slow radio, our own plan: there for %u %% of what it announces, %u visits in 20 rounds\\n", promise, visits);
  assert(promise >= 88u && visits <= 45u);                                                    /* slots 0 and 2 are one visit */
  /* The same with a neighbour's device in the air whose slots are ours, so that it is heard all the time (live66): it must not end the search (0019). */
  struct nw_awdl_proto stranger; const u8 far[6] = {2, 0xaa, 0xbb, 0xcc, 0xdd, 0x44};
  /* The second time with a packet every 4 s of a connection that is gone: nobody answers it, and it must not end the search either (live69, 0020). */
  static u8 last[14 + 40 + 20 + 600]; memcpy(last, mac, 6); last[12] = 0x86; last[13] = 0xdd; last[14] = 0x60; last[14 + 4] = 620 >> 8; last[14 + 5] = 620 & 255; last[14 + 6] = 6; last[14 + 40 + 12] = 0x50;
  for (unsigned gone = 0; gone < 2u; gone++) {
  unsigned all = 0, most = 0, strange = 0, sent = 0;
  for (unsigned n = 0; n < 32u; n++) {
    assert(!nw_wifi_awdl_configure(1, NW_AWDL_OPER_MODE_AUTO, NULL)); assert(!nw_wifi_awdl_set_service_tlvs(service, sizeof(service))); nw_mainline_run();
    assert(!nw_awdl_proto_init(&stranger, far, ticks)); nw_awdl_proto_set_country(&stranger, "VN"); nw_awdl_proto_set_enabled(&stranger, true, NW_AWDL_OPER_MODE_AUTO, ticks);
    assert(!nw_awdl_proto_init(&phone, mac, ticks - 33u * n)); nw_awdl_proto_set_country(&phone, "VN"); nw_awdl_proto_set_enabled(&phone, true, NW_AWDL_OPER_MODE_AUTO, ticks - 33u * n);
    if (hw_roc_running) simulate_hw_roc_expire();
    struct slow_radio r = {.asked = hw_roc_starts, .stranger = &stranger, .comes = ticks + 4000u, .gone = gone != 0u, .talk = gone ? last : NULL, .every = 4000u}; const u64 from = r.comes; slow_radio_run(&r, &phone, 34000u, true); sent += r.out;
    const unsigned after = (unsigned)(ticks - from); all += after; if (after > most) most = after; strange += r.strange;
    if (hw_roc_running) simulate_hw_roc_expire();
    assert(!nw_wifi_awdl_configure(0, NW_AWDL_OPER_MODE_OFF, NULL)); nw_mainline_run(); if (hw_roc_running) simulate_hw_roc_expire();
  }
  printf("AirDrop, slow radio, a neighbour's weak device in the air (heard %u times)%s: the one beside us heard after %u ms, %u at most (32 devices)\\n", strange,
         gone ? " and a connection that is gone" : "", all / 32u, most);
  assert(strange >= 32u && all / 32u < 2500u && most < 8000u && (sent != 0u) == (gone != 0u));
  }
  nw_wifi_awdl_early(0); nw_wifi_awdl_search(0); nw_wifi_awdl_priority(0); nw_wifi_awdl_keep_slots(0); mock_roc_defer_ready = false;
  assert(!nw_wifi_awdl_set_service_tlvs(NULL, 0u)); nw_wifi_disconnect(); nw_mainline_run();
}
/* A connection runs and nothing is offered any more, as in a transfer: the slots of its plan are kept, neighbours in one visit (0017). */
static void a_connection_keeps_its_slots(void) {
  static const u16 plan[16] = {5745, 5745, 5745, 5745, 5745, 5745, 0, 0, 2437, 5745, 5745, 5745, 5745, 5745, 0, 0}; /* a Mac's in a transfer (live61) */ const u8 mac[6] = {2, 0xaa, 0xbb, 0xcc, 0xdd, 0x36};
  static u8 tcp[14 + 40 + 20 + 600]; memcpy(tcp, mac, 6); tcp[12] = 0x86; tcp[13] = 0xdd; tcp[14] = 0x60; tcp[14 + 4] = 620 >> 8; tcp[14 + 5] = 620 & 255; tcp[14 + 6] = 6; tcp[14 + 40 + 12] = 0x50;
  struct nw_awdl_proto phone; hw_roc_running = false; mock_roc_defer_ready = true; authorized_fixture();
  lx_shared_spin_lock(&boundary_lock); status.freq_mhz = 5600u; lx_shared_spin_unlock(&boundary_lock); nw_awdl_bridge_notify_country("VN");
  nw_wifi_awdl_keep_slots(1); nw_wifi_awdl_early(1); nw_wifi_awdl_priority(1);
  assert(!nw_wifi_awdl_set_service_tlvs(NULL, 0u) && !nw_wifi_awdl_configure(1, NW_AWDL_OPER_MODE_AUTO, NULL)); nw_mainline_run();
  assert(!nw_awdl_proto_init(&phone, mac, ticks)); nw_awdl_proto_set_country(&phone, "VN"); nw_awdl_proto_set_enabled(&phone, true, NW_AWDL_OPER_MODE_AUTO, ticks);
  assert(!nw_awdl_proto_set_chanseq_mhz(&phone, plan, 16u));                                 /* it leads, and we take its plan over */
  if (hw_roc_running) simulate_hw_roc_expire();
  struct slow_radio r = {.asked = hw_roc_starts, .plan = plan}; slow_radio_run(&r, &phone, 60000u, true); assert(r.heard);
  r.talk = tcp; slow_radio_run(&r, &phone, 4000u, false); r.promised = r.kept = r.visits = r.away = 0; slow_radio_run(&r, &phone, 20u * 1048u, false);
  printf("AirDrop, slow radio, a connection with nothing offered: there for %u %% of its slots, %u visits in 20 rounds, %u %% of the time away from the network\\n",
         r.kept * 100u / r.promised, r.visits, r.away * 100u / (20u * 1048u));
  assert(r.kept * 100u / r.promised >= 93u && r.visits <= 42u);
  /* The same connection, near and far (0018): the rate goes up as far as it may, comes down to what arrives, up again, and never above the highest. */
  static const struct { unsigned most, reach, fastest, through; } walk[] = {{54, 0, 54, 97}, {54, 24, 36, 97}, {54, 6, 12, 97}, {54, 0, 54, 97}, {36, 0, 36, 97}, {0, 0, 0, 97}};
  r.every = 5u;
  for (unsigned i = 0; i < sizeof(walk) / sizeof(walk[0]); i++) {
    nw_wifi_awdl_rate((int)walk[i].most); r.reach = walk[i].reach; slow_radio_run(&r, &phone, 6000u, false);
    r.out = r.through = r.slowest = r.fastest = 0; slow_radio_run(&r, &phone, 20000u, false);
    printf("AirDrop's data, %u Mbit/s at most, the other hears up to %u: sent at %u to %u, %u %% of %u arrive\\n", walk[i].most, walk[i].reach ? walk[i].reach : 54u, r.slowest, r.fastest, r.through * 100u / r.out, r.out);
    assert(r.out > 1000u && r.fastest == walk[i].fastest && r.through * 100u / r.out >= walk[i].through);
  }
  nw_wifi_awdl_rate(0);
  if (hw_roc_running) simulate_hw_roc_expire();
  nw_wifi_awdl_early(0); nw_wifi_awdl_priority(0); nw_wifi_awdl_keep_slots(0); mock_roc_defer_ready = false;
  assert(!nw_wifi_awdl_configure(0, NW_AWDL_OPER_MODE_OFF, NULL)); nw_mainline_run(); if (hw_roc_running) simulate_hw_roc_expire();
  nw_wifi_disconnect(); nw_mainline_run();
}
/* On which channels AirDrop meets others, by country (0013). */
static void channels_by_country(void) {
  static const struct { char cc[3]; u32 mhz[4]; } plans[] = {{"US", {5220, 5220, 2437, 5745}}, {"VN", {5745, 5745, 2437, 5745}}, {"DE", {5220, 5220, 2437, 5220}}, {"CN", {5745, 5745, 2437, 5745}}};
  static const u8 slots[4] = {0, 2, 8, 10}, mac[6] = {2, 0xaa, 0xbb, 0xcc, 0xdd, 0x34}; static struct nw_awdl_proto p;
  for (unsigned n = 0; n < 4u; n++) {
    assert(!nw_awdl_proto_init(&p, mac, ticks)); nw_awdl_proto_set_country(&p, plans[n].cc); nw_awdl_proto_set_enabled(&p, true, NW_AWDL_OPER_MODE_AUTO, ticks);
    for (unsigned i = 0; i < 4u; i++) if (nw_awdl_proto_slot_freq_mhz(&p, slots[i], ticks) != plans[n].mhz[i]) {
      printf("AirDrop in %s: slot %u is on %u MHz\\n", plans[n].cc, slots[i], nw_awdl_proto_slot_freq_mhz(&p, slots[i], ticks)); abort();
    }
  }
}
/* The supplicant has en0 and nothing else. mac80211 has a notice for every packet AirDrop sent, all in one go when the visit ends, and the supplicant's queue
 * holds 128: a visit with more than that closed its session, which leaves the network, and nobody joined again (m3-log62 and 63). */
static void the_supplicant_is_left_alone(void) {
  static u8 psf[NW_AWDL_MAX_FRAME_LEN]; size_t len = 0; struct nw_awdl_proto phone; const u8 mac[6] = {2, 0xaa, 0xbb, 0xcc, 0xdd, 0x35};
  static const u16 announced[16] = {5745, 5745, 5745, 5745, 5745, 0, 0, 0, 2437, 5745, 5745, 5745, 5745, 5745, 0, 0};
  uint64_t session; u8 bytes[64]; struct nw_control_builder info; struct nw_control_stats stats; unsigned sent = 0;
  assert(!nw_wifi_control_attach(&session) && !nw_control_begin(&info, bytes, sizeof(bytes), NW_CONTROL_REQUEST, NW_CONTROL_INFO, 1, session, 0, 0));
  assert(!nw_wifi_control_receive(session, info.length, copy_message, bytes)); nw_wifi_control_poll(); lx_pump();
  hw_roc_running = false; ticks = (ticks + 3u) & ~3ull; authorized_fixture();
  lx_shared_spin_lock(&boundary_lock); status.freq_mhz = 5180u; lx_shared_spin_unlock(&boundary_lock);
  assert(!nw_wifi_awdl_set_chanseq(announced, 16u) && !nw_wifi_awdl_configure(1, NW_AWDL_OPER_MODE_AUTO, NULL)); nw_mainline_run();
  assert(!nw_awdl_proto_init(&phone, mac, ticks)); nw_awdl_proto_set_country(&phone, "CN"); nw_awdl_proto_set_enabled(&phone, true, NW_AWDL_OPER_MODE_AUTO, ticks);
  assert(!nw_awdl_proto_build_psf(&phone, ticks * 1000ULL, psf, sizeof(psf), &len) && nw_awdl_mgmt_rx_hook(psf, len, 5745u, -40, ticks * 1000ULL) == 1);
  u8 eth[14 + 600] = {0}; memcpy(eth, mac, 6); eth[12] = 0x86; eth[13] = 0xdd; eth[14] = 0x60;
  const unsigned notices = wireless_events;
  for (unsigned i = 0; i < 4000u && sent < 200u; i++) {
    if (!hw_roc_running || hw_roc_freq != 5745u) { if (hw_roc_running) simulate_hw_roc_expire(); sent = 0; ticks += 4u; nw_mainline_run(); }
    if (!hw_roc_running || hw_roc_freq != 5745u) continue;
    const unsigned before = tx_frames; (void)nw_wifi_awdl_tx(eth, sizeof(eth)); nw_mainline_run(); sent += tx_frames - before;
    nw_awdl_mgmt_tx_compl_hook(0u, last_tx_frame, last_tx_len);
  }
  assert(sent >= 200u); simulate_hw_roc_expire(); for (unsigned i = 0; i < 8u; i++) { nw_wifi_control_poll(); lx_pump(); }
  nw_wifi_control_stats_get(&stats);
  printf("AirDrop, %u packets in one visit: the supplicant got %u notices of it, its session is %s\\n", sent, wireless_events - notices, stats.active_session == session ? "there" : "lost");
  assert(stats.active_session == session && wireless_events == notices);
  assert(!nw_wifi_awdl_configure(0, NW_AWDL_OPER_MODE_OFF, NULL)); nw_mainline_run(); if (hw_roc_running) simulate_hw_roc_expire();
  nw_wifi_disconnect(); nw_mainline_run(); nw_wifi_control_detach(session); nw_wifi_control_poll(); lx_pump();
}
/* Without a network AirDrop gets no radio time (0001), and the worker is not woken for its slots either; with one it is as before. */
static void rest_while_held(void) {
  authorized_fixture(); assert(!nw_wifi_awdl_configure(1, NW_AWDL_OPER_MODE_AUTO, NULL)); nw_mainline_run();
  ticks += 16u; nw_mainline_run(); assert(nw_awdl_bridge_next_wait_ms(1000u) <= 16u);
  nw_wifi_disconnect(); for (unsigned i = 0; i < 8u; i++) { ticks += 16u; nw_mainline_run(); }
  if (hw_roc_running) simulate_hw_roc_expire();
  unsigned woken = 0; const unsigned starts = hw_roc_starts;
  for (const u64 from = ticks; ticks - from < 60000u; woken++) { const unsigned wait = nw_awdl_bridge_next_wait_ms(1000u); assert(wait); ticks += wait; nw_mainline_run(); }
  printf("AirDrop without a network: %u times awake in a minute\\n", woken); assert(woken <= 61u && hw_roc_starts == starts);
  authorized_fixture(); nw_mainline_run(); assert(nw_awdl_bridge_next_wait_ms(1000u) <= 16u);
  for (unsigned i = 0; i < 1000u && hw_roc_starts == starts; i++) { ticks += 16u; nw_mainline_run(); }
  assert(hw_roc_starts > starts); if (hw_roc_running) simulate_hw_roc_expire();
  assert(!nw_wifi_awdl_configure(0, NW_AWDL_OPER_MODE_OFF, NULL)); nw_mainline_run(); nw_wifi_disconnect(); nw_mainline_run();
}
int main(void) {
'''),
    ('  /* Test 8-slot bounded action TX queue cap while ROC is IDLE/held */\n',
     '  lost_packets_sent_again();\n  packets_in_one_frame();\n  /* Test 8-slot bounded action TX queue cap while ROC is IDLE/held */\n'),
    ('  nw_mainline_shutdown(); ieee80211_unregister_hw(expected_hw);', '  silence_counts_while_listening(dev);\n  the_supplicant_is_left_alone();\n  announced_slots_are_kept();\n\n  channels_by_country();\n  slots_from_their_beginning();\n  a_connection_keeps_its_slots();\n  rest_while_held();\n  power_save_kept(dev);\n  link_kind_told(dev);\n  nw_mainline_shutdown(); ieee80211_unregister_hw(expected_hw);')):
    if text.count(old) != 1:
        sys.exit(f'{test.name} is not the one this test knows: {old[:60]}')
    text = text.replace(old, new)
test.write_text(text)

flags = ['-std=gnu11', '-O1', '-g', '-w', '-fsanitize=address,undefined', '-fno-omit-frame-pointer', '-DCONFIG_CFG80211=1', '-DCONFIG_MAC80211=1',
         '-DCONFIG_MAC80211_STA_HASH_MAX_SIZE=0', '-DCONFIG_MAC80211_RC_DEFAULT=""', '-fno-strict-aliasing', '-fwrapv', '-ffunction-sections',
         '-Wno-incompatible-pointer-types', '-include', 'lx_pci.h']
flags += [f for d in (module / 'shim/include', module / 'include', stage / 'src', module / 'out/pinned', module / 'out') for f in ('-I', str(d))]
radio = {'src/nw_wifi.c', 'src/nw_mainline.c', 'src/nw_debug.c', 'src/nw_mhi.c', 'src/nw_pci.c', 'src/nw_qrtr.c', 'src/nw_qrtr_mhi.c', 'shim/src/mhi_hook.c'}
jobs = [(test, out / 'test.o', [])]
for line in (module / 'tools/sources.txt').read_text().split('\n'):
    tree, _, name = line.strip().rpartition(':')
    if not name or name.startswith('#') or line.startswith('#') or name in radio or tree in ('ath12k', 'mhi', 'qmi'):
        continue
    source = module / 'out' / ('' if tree == 'generated' else tree) / name if tree else (stage if name.startswith(('src/', 'shim/')) else module) / name
    extra = ['-I', str(module / 'out' / tree)] if tree in ('mac80211', 'cfg80211') else []
    if tree == 'crypto' or name == 'src/nw_crypto_mac80211.c':
        extra += ['-I', str(module / 'shim/crypto'), '-I', str(module / 'out/crypto')]
    if name in ('src/nw_fils.c', 'src/nw_crypto_mac80211.c'):
        extra += ['-I', str(module / 'out/mac80211')]
    if name.startswith('src/nw_cfg80211_'):
        extra += ['-I', str(module / 'out/cfg80211')]
    if tree == 'crypto' and name == 'aes-siv.c':
        extra += ['-Daes_siv_encrypt=nw_aes_siv_encrypt', '-Daes_siv_decrypt=nw_aes_siv_decrypt']
    jobs.append((source, out / f'{tree}_{source.stem}.o', extra))


def build(job):
    source, target, extra = job
    return subprocess.run(['clang', '-c', *extra, *flags, str(source), '-o', str(target)], capture_output=True, text=True)


with ThreadPoolExecutor(8) as pool:
    for job, result in zip(jobs, pool.map(build, jobs)):
        if result.returncode:
            sys.exit(f'{job[0]}:\n{result.stderr[-3000:]}')
done = subprocess.run(['clang', '-fsanitize=address,undefined', '-Wl,-dead_strip', *[str(t) for _, t, _ in jobs], '-o', str(out / 'core_runtime')],
                      capture_output=True, text=True)
if done.returncode:
    sys.exit(done.stderr[-3000:])
# Whom the tablet follows (0021): its own small program, only the protocol.
subprocess.run(['clang', '-std=gnu11', '-O1', '-g', '-w', '-fsanitize=address,undefined', '-I', str(module / 'include'), str(Path(__file__).with_name('awdl_leader.c')),
                str(stage / 'src/nw_awdl_proto.c'), str(stage / 'src/nw_p2p_awdl.c'), '-o', str(out / 'awdl_leader')], check=True)
failed = subprocess.run([str(out / 'awdl_leader')], timeout=60).returncode
sys.exit(failed or subprocess.run([str(out / 'core_runtime')], timeout=60, env={**os.environ, 'UBSAN_OPTIONS': 'halt_on_error=1'}).returncode)
