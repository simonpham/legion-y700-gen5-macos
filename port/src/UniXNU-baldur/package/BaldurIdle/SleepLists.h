// SPDX-License-Identifier: BSD-2-Clause-Patent
// The power controller's own two lists: what it asks for when the last core has gone, and again before the first one is back. It sends them itself, so nothing of
// ours has to run while a supply is away. Linux fills them the same way (drivers/soc/qcom/rpmh.c, rpmh_flush; rpmh-rsc.c, __tcs_buffer_write).
//
// First they carry only what already stands, with the same value in both: no supply changes. It shows whether the controller sends them at all, which each
// command's status says afterwards. Only then does the sleeping list take something away, and only what is named here: kMayGo.
// Only the last core writes here, all others stopped and no request of a driver under way.
#pragma once
#include <stdint.h>
#include "QcomRpmh.h"

namespace baldur_lists {

constexpr uint32_t kSlotsAt = 0xd00;                                    // qcom,tcs-offset
constexpr uint32_t kRunning = 3, kSleeping = 3, kWaking = 5, kEnd = 7;  // qcom,tcs-config: 3 slots for the running state, 2 sleeping, 2 waking
constexpr uint32_t kIssued = 1u << 8, kCompleted = 1u << 16;            // a command's status
constexpr uint32_t kWrite = 1u << 16 | 8, kAnswer = 1u << 8;            // CMD_MSGID_WRITE, _LEN; _RESP_REQ
constexpr uint32_t kBus = 5, kCommit = 1u << 30, kTraffic = 1u << 29;
constexpr unsigned kMost = 8;
// The sound block's bus: no core works through it, and nothing plays while all of them stand still. Never SN4, which holds the main supply.
constexpr const char *kMayGo[] = {"LP0"};
constexpr unsigned kGoing = sizeof kMayGo / sizeof *kMayGo;

struct Request { uint32_t address, value; };

// The buses that our drivers asked for, and that the controller has acknowledged. Each word commits by itself, so their order does not matter.
inline unsigned standing(const QcomRpmhAsked *asked, unsigned count, Request (&out)[kMost])
{
    unsigned n = 0;
    for (unsigned i = 0; i < count && n < kMost; ++i)
        if (asked[i].acknowledged && (asked[i].address >> 16 & 7) == kBus && (asked[i].value & (kCommit | kTraffic)) == (kCommit | kTraffic))
            out[n++] = {asked[i].address, asked[i].value};
    return n;
}

// The same requests for the sleeping list, those at the addresses GOING taken back. Returns how many that are.
inline unsigned without(const Request *all, unsigned count, const uint32_t (&going)[kGoing], Request (&out)[kMost])
{
    unsigned n = 0;
    for (unsigned i = 0; i < count; ++i) {
        out[i] = all[i];
        for (const uint32_t address : going)
            if (address && all[i].address == address) out[i].value = kCommit, ++n;
    }
    return n;
}

// Rsc: rd(offset), wr(offset, value) from the begin of the drv's registers.
template <typename Rsc> bool clear(const Rsc &rsc, const QcomRscLayout &l)
{
    bool empty = true;
    for (uint32_t slot = kSleeping; slot < kEnd; ++slot) {
        const uint32_t at = kSlotsAt + l.tcs_stride * slot + l.cmd_enable;
        rsc.wr(at, 0);
        empty = empty && !rsc.rd(at);
    }
    return empty;
}

// nullptr: both lists are in place. Else why not, and then both are empty, or as somebody else left them.
template <typename Rsc> const char *fill(const Rsc &rsc, const Request *sleeping, const Request *waking, unsigned count)
{
    const uint32_t config = rsc.rd(0x0c), slots = config >> 12 & 0x3f, commands = config >> 27 & 0x1f;                 // drv 2's share
    if (slots < kEnd || slots > 16 || commands > 16) return "the controller has not the slots we know";
    if (!count) return "no request of ours to put there";
    if (count > commands) return "more requests than a list has room for";
    const QcomRscLayout l = qcom_rsc_layout(rsc.rd(0));
    for (uint32_t slot = 0; slot < kRunning; ++slot) {
        const uint32_t base = kSlotsAt + l.tcs_stride * slot;
        if (!(rsc.rd(base + l.status) & 1) || rsc.rd(base + l.cmd_enable)) return "a request is still under way";
    }
    for (uint32_t slot = kSleeping; slot < kEnd; ++slot)
        if (rsc.rd(kSlotsAt + l.tcs_stride * slot + l.cmd_enable)) return "somebody else's requests are in them";
    bool whole = true;
    for (unsigned half = 0; half < 2; ++half) {
        const Request *list = half ? waking : sleeping;
        const uint32_t base = kSlotsAt + l.tcs_stride * (half ? kWaking : kSleeping);
        for (unsigned c = 0; c < count; ++c) {
            const uint32_t at = base + l.cmd_stride * c;
            rsc.wr(at + l.cmd_msgid, kWrite | (half ? kAnswer : 0));    // nobody is there to hear an answer when the last core has gone
            rsc.wr(at + l.cmd_addr, list[c].address);
            rsc.wr(at + l.cmd_data, list[c].value);
            whole = whole && rsc.rd(at + l.cmd_addr) == list[c].address && rsc.rd(at + l.cmd_data) == list[c].value;
        }
    }
    const auto on = [&](uint32_t slot) {
        const uint32_t at = kSlotsAt + l.tcs_stride * slot + l.cmd_enable;
        rsc.wr(at, (1u << count) - 1);
        return rsc.rd(at) == (1u << count) - 1;
    };
    whole = whole && on(kWaking) && on(kSleeping);                      // never the list that takes away without the one that gives back
    if (whole) return nullptr;
    (void)clear(rsc, l);
    return "they do not read back as written";
}

// One bit for each command of a list that has the MARK in its status.
template <typename Rsc> uint32_t marked(const Rsc &rsc, uint32_t slot, unsigned count, uint32_t mark)
{
    const QcomRscLayout l = qcom_rsc_layout(rsc.rd(0));
    uint32_t bits = 0;
    for (unsigned c = 0; c < count; ++c)
        bits |= uint32_t((rsc.rd(kSlotsAt + l.tcs_stride * slot + l.cmd_stride * c + l.cmd_status) & mark) != 0) << c;
    return bits;
}

}  // namespace baldur_lists
