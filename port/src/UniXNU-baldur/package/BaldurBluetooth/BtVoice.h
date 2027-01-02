// SPDX-License-Identifier: BSD-2-Clause-Patent
// A headset's microphone: the "voice link" that carries speech both ways, in the words this radio understands.
// Origin: yzddmr6/onepluspad-2pro-macos 58fbb28 (1.3.0), ErhaiBtHciShim.h: enhanceScoCmd, setWideBand (with wuyi-levard) and 88ff123 (the cause by
// nadelacruz-00), for the same radio (UPSTREAM). Here a part of its own, with a switch and with what the log needs.
//
// macOS's bluetoothd expects an Apple radio, which codes the speech itself: CVSD, or mSBC once a vendor command has said so for the link. It hands over
// 16-bit samples and asks with Setup/Accept_Synchronous_Connection (0x0428/0x0429), which can name neither mSBC nor the way the samples come. The WCN7860
// got those unchanged, so a wide-band headset was sent raw samples. The enhanced commands (0x043d/0x043e) name both; the values are those of Linux
// net/bluetooth/hci_conn.c hci_enhanced_setup_sync, the data path is HCI (Core Spec Vol 4 Part E 7.1.45, 7.1.46).
//
// Which link AirPods get depends on the radio that bluetoothd believes in: a BCM4388C2 (generation 0x18; from 0x14 on, read from macOS's own bluetoothd) asks
// for stereo in 2-EV5 packets, which take three slots. The WCN7860 has none of those (LMP feature 47) and refuses, 14 times of 14. A BCM4377 (0x13) asks for
// one channel in 2-EV3.
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace baldurbt {

struct BtVoice {
  enum : uint32_t {kLinks = 1, kOneChannel = 2};   // baldur-bt-voice
  static constexpr uint16_t kNobody = 0xffff;
  static constexpr uint8_t kCvsd = 0x02, kHosts = 0x03, kSamples = 0x04, kMsbc = 0x05;      // coding formats, Assigned Numbers 2.11

  uint32_t mode = 0;
  uint16_t wide = kNobody;           // the connection whose voice link is to be mSBC
  uint32_t asked = 0, made = 0;      // voice links asked for and made, for the log
  uint8_t coding = 0, answer = 0;    // of the last one: how the speech goes over the air, and the radio's answer

  uint8_t chip() const { return mode & kOneChannel ? 0x92 : 0xb8; }      // BCM4377, BCM4388C2

  void reset() { wide = kNobody; }
  void wideBand(bool on, const uint8_t *le16)
  {
    const uint16_t handle = handleOf(le16);
    if (on) wide = handle;
    else if (wide == handle) wide = kNobody;
  }
  void gone(uint16_t handle) { if (wide == handle) wide = kNobody; }
  void answered(uint8_t status) { answer = status; if (!status) ++made; }      // Synchronous Connection Complete

  // A whole command as it goes over the line (01, opcode, length, parameters). Puts the enhanced one in its place and returns its length, or 0: not one of the two,
  // or nothing to say it with (A-law and u-law over the air, a malformed one: the radio's to judge).
  size_t name(uint8_t *frame, size_t room)
  {
    if (!(mode & kLinks) || frame[2] != 0x04 || (frame[1] != 0x28 && frame[1] != 0x29)) return 0;
    const bool accept = frame[1] == 0x29;
    const size_t link = accept ? 6 : 2;                 // an address or a handle, before the fields that both have
    const size_t size = link + 57;
    if (frame[3] != link + 15 || room < 4 + size) return 0;
    uint8_t old[21];
    for (size_t i = 0; i < link + 15; ++i) old[i] = frame[4 + i];
    const uint8_t *const f = old + link;                // bandwidths 8, latency 2, voice setting 2, effort 1, packets 2

    // An accepted link is known by its address only, and there is never more than one.
    const bool isWide = accept ? wide != kNobody : wide == handleOf(old);
    uint16_t bandwidth;
    uint8_t host = kSamples;
    switch (f[10] & 3) {                                // how the host wants the air side coded
    case 0: coding = isWide ? kMsbc : kCvsd; break;
    case 3: coding = isWide && !accept ? kMsbc : kHosts; break;      // "not at all": mSBC is set up this way too; else the host codes itself (AirPods' AAC-ELD)
    default: return 0;
    }
    if (coding == kHosts) host = kHosts, bandwidth = 8000;
    else bandwidth = coding == kMsbc ? 32000 : 16000;

    for (size_t i = 0; i < size; ++i) frame[4 + i] = 0;
    frame[1] = accept ? 0x3e : 0x3d;
    frame[3] = uint8_t(size);
    for (size_t i = 0; i < link; ++i) frame[4 + i] = old[i];
    uint8_t *const e = frame + 4 + link;
    for (size_t i = 0; i < 8; ++i) e[i] = f[i];
    e[8] = e[13] = coding;
    e[18] = e[20] = 60;                                 // a codec's frame
    e[22] = e[26] = uint8_t(bandwidth);
    e[23] = e[27] = uint8_t(bandwidth >> 8);
    e[30] = e[35] = host;
    e[40] = e[42] = 16;                                 // bits
    e[44] = e[45] = 2;                                  // two's complement. Data path 0, HCI, and no transport unit
    e[52] = f[8], e[53] = f[9];
    e[54] = f[13], e[55] = f[14];
    e[56] = f[12];
    ++asked;
    return 4 + size;
  }

  static uint16_t handleOf(const uint8_t *le16) { return uint16_t(le16[0] | (le16[1] & 0x0f) << 8); }
};

}  // namespace baldurbt
