// SPDX-License-Identifier: BSD-2-Clause-Patent
// The power controller's own two lists: what it asks for when the last core has gone, and again before the first one is back. It sends them itself, so nothing of
// ours has to run while a supply is away. Linux fills them the same way (drivers/soc/qcom/rpmh.c, rpmh_flush; rpmh-rsc.c, __tcs_buffer_write).
//
// First they carry only what already stands, with the same value in both, and one witness: the waking list asks for the memory at its high clock, which has a
// register of its own to be read from. If it runs that fast when the first core is back, the controller has sent the list; nobody else could have. (A command's own
// status said nothing in the first run, sent or not, and asked where a bus stands, the controller answers 0, always: it knows the question for voltages only.) Only
// then does the sleeping list take something away, and only what is named here: kMayGo, up to the stage that is wanted.
// Only the last core writes here, all others stopped and no request of a driver under way.
#pragma once
#include <stdint.h>
#include "QcomRpmh.h"
#include "SleepSteps.h"

namespace baldur_lists {

constexpr uint32_t kSlotsAt = 0xd00;                                    // qcom,tcs-offset
constexpr uint32_t kRunning = 3, kSleeping = 3, kWaking = 5, kEnd = 7;  // qcom,tcs-config: 3 slots for the running state, 2 sleeping, 2 waking
constexpr uint32_t kIssued = 1u << 8, kCompleted = 1u << 16;            // a command's status
constexpr uint32_t kWrite = 1u << 16 | 8, kAnswer = 1u << 8;            // CMD_MSGID_WRITE, _LEN; _RESP_REQ
constexpr uint32_t kBus = 5, kCommit = 1u << 30, kTraffic = 1u << 29;
constexpr unsigned kPerSlot = 16, kEach = 2;                            // a slot's room, and the slots of each list; the controller sends both, one after the other
constexpr unsigned kMost = kPerSlot * kEach;
// What may go while all cores stand still, from which stage of baldur-sleep-lists on; it is back before one of them runs. Never SN4, Wi-Fi's way to the memory, nor
// mmcx.lvl: without that the display's controller forgets everything (yzddmr6's port).
// The last stage leaves no bus and not the crystal's clock, so the main supply (CX) goes, and the memory refreshes itself. Whoever could still send the chip there while
// working has to rest first: see `last` below. The serial buses' QUP1 is asked for by the boot program for ever; in the running state it stays, Bluetooth hangs on it.
struct Going {const char *name; uint32_t stage, awake;};                // awake: only a supply's, if nobody's word for it is known
constexpr uint32_t kLast = 4;
constexpr Going kMayGo[] = {
    {"LP0", 2, 0},                                                      // the sound block's: nothing plays then
    {"MM0", 3, 0},                                                      // the display's, video's and cameras' way to the memory: the boot program's word, with the panel dark
    {"CN0", 3, 0},                                                      // the way to everybody's settings: only a core goes there
    {"SN0", kLast, 0},                                                  // the system's, the boot program's word
    {"QUP1", kLast, 0},
    {"SH0", kLast, 0},                                                  // the way to the memory and the memory itself: ours (BaldurPower)
    {"MC0", kLast, 0},
    {"xo.lvl", kLast, 3},                                               // the crystal
};
constexpr unsigned kGoing = sizeof kMayGo / sizeof *kMayGo;
constexpr uint32_t kStages = kLast;
struct Found {uint32_t address, left;};                                 // for each of kMayGo: where it is, and what the boot program asked for, 0 if nothing

// What has to be true before the last stage: nullptr, or why it is stage 3 instead.
struct Ready {bool storage, radio, cache, graphics, serial, charger, votes;};
constexpr const char *last(const Ready &r)
{
    return !r.storage ? "the storage does not rest with its domains" : !r.radio ? "the radio has its way to the memory" :
           !r.cache ? "the sound processor's part of the system cache is not reserved" :
           !r.graphics ? "the graphics block does not rest" : !r.serial ? "Bluetooth's serial line does not rest" :
           !r.charger ? "the charger's processor is awake" : !r.votes ? "the clock votes cannot be read" : nullptr;
}

struct Request { uint32_t address, value; };

constexpr bool isTraffic(uint32_t address, uint32_t value) { return (address >> 16 & 7) == kBus && value & kTraffic; }

// Both lists: the buses that our drivers asked for, if the controller has acknowledged them, and of kMayGo those that the boot program left standing.
// TAKEN: how many the sleeping list takes away.
struct Lists {Request asleep[kMost], waking[kMost]; unsigned count, taken;};
inline void compose(const QcomRpmhAsked *asked, unsigned count, const Found (&found)[kGoing], uint32_t stage, Lists &out)
{
    out.count = out.taken = 0;
    const auto add = [&](uint32_t address, uint32_t value, bool goes) {
        if (out.count >= kMost) return;
        out.waking[out.count] = {address, value};
        out.asleep[out.count++] = {address, goes ? kCommit : value};
        out.taken += goes;
    };
    for (unsigned i = 0; i < count; ++i) {
        if (!asked[i].acknowledged || !isTraffic(asked[i].address, asked[i].value) || !(asked[i].value & kCommit)) continue;
        bool goes = false;
        for (unsigned g = 0; g < kGoing; ++g) goes = goes || (kMayGo[g].stage <= stage && found[g].address == asked[i].address);
        add(asked[i].address, asked[i].value, goes);
    }
    for (unsigned g = 0; g < kGoing; ++g) {
        if (kMayGo[g].awake) {                                          // a supply: ours as we asked for it, else as it has to be
            uint32_t awake = kMayGo[g].awake;
            for (unsigned i = 0; i < count; ++i) if (asked[i].address == found[g].address) awake = asked[i].acknowledged ? asked[i].value : 0;
            if (kMayGo[g].stage > stage || !found[g].address || !awake || out.count >= kMost) continue;
            out.asleep[out.count] = {found[g].address, 0}, out.waking[out.count++] = {found[g].address, awake}, ++out.taken;
            continue;
        }
        bool ours = false;                                              // asked for by us, acknowledged or not: then the boot program's word is history
        for (unsigned i = 0; i < count; ++i) ours = ours || asked[i].address == found[g].address;
        if (kMayGo[g].stage <= stage && !ours && isTraffic(found[g].address, found[g].left)) add(found[g].address, found[g].left | kCommit, true);
    }
}

// For the lab: words like "SN0:0 xo.lvl:0:3", NAME:ASLEEP[:AWAKE] in hexadecimal, to see which request holds what. AWAKE is left out when it is known.
// A supply has three requests: L1D_E0 its voltage, L1D_E0+4 on or off, L1D_E0+8 its mode. With "=" for the first ":" the request is not in the lists: the last
// core takes it back itself, in the words' order (SleepSteps.h).
constexpr unsigned kTries = 20;
struct Try {char name[9]; bool given, step; uint32_t address, asleep, awake, at;};                       // address 0: there is no such request here
struct Tries {Try all[kTries]; unsigned count;};
inline const char *parse(const char *text, Tries &out)                                         // nullptr: every word was understood
{
    out.count = 0;
    const auto number = [&](uint32_t &value) {
        unsigned digits = 0;
        for (value = 0;; ++text, ++digits) {
            const char c = *text;
            const int v = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
            if (v < 0) return digits > 0 && digits <= 8;
            value = value << 4 | uint32_t(v);
        }
    };
    const auto wrong = [&](const char *why) { out.count = 0; return why; };
    for (;;) {
        while (*text == ' ') ++text;
        if (!*text) return nullptr;
        if (out.count == kTries) return wrong("too many words");
        Try t = {};
        unsigned n = 0;
        for (; *text && *text != ':' && *text != '=' && *text != ' ' && *text != '+'; ++text) if (n < 8) t.name[n++] = *text; else return wrong("a name has eight letters at most");
        if (n && *text == '+') {
            ++text;
            if (!number(t.at) || (t.at != 4 && t.at != 8)) return wrong("after a name come +4 or +8, a supply's switch and its mode");
        }
        t.step = *text == '=';
        if (!n || (*text != ':' && !t.step) || (++text, !number(t.asleep))) return wrong("a word is NAME:ASLEEP or NAME:ASLEEP:AWAKE, in hexadecimal");
        if (*text == ':') {
            ++text;
            if (!number(t.awake)) return wrong("a word is NAME:ASLEEP or NAME:ASLEEP:AWAKE, in hexadecimal");
            t.given = true;
        }
        if (*text && *text != ' ') return wrong("words are separated by a space");
        out.all[out.count++] = t;
    }
}
// Over what the lists have already, or out of them into the steps. A request whose value awake nobody knows is left alone: it could not be given back. Returns
// how many went in.
static_assert(kTries <= baldur_steps::kMost);
inline unsigned apply(const Tries &tries, const QcomRpmhAsked *asked, unsigned count, Lists &out, baldur_steps::Steps &steps)
{
    unsigned in = 0;
    steps.count = steps.down = steps.silent = 0;
    for (unsigned n = 0; n < tries.count; ++n) {
        const Try &t = tries.all[n];
        if (!t.address) continue;
        const bool bus = (t.address >> 16 & 7) == kBus;
        unsigned at = 0;
        while (at < out.count && out.waking[at].address != t.address) ++at;
        uint32_t awake = t.awake;
        bool known = t.given || at < out.count;
        if (!t.given && at < out.count) awake = out.waking[at].value;
        for (unsigned i = 0; !known && i < count; ++i)
            if (asked[i].address == t.address && asked[i].acknowledged) known = true, awake = asked[i].value;
        if (t.step) {
            if (!known) continue;
            const uint32_t commit = bus ? kCommit : 0;
            steps.all[steps.count++] = {t.address, t.asleep | commit, awake | commit};
            if (at < out.count) --out.count, out.asleep[at] = out.asleep[out.count], out.waking[at] = out.waking[out.count];
            ++in;
            continue;
        }
        if (!known || at >= kMost) continue;
        out.asleep[at] = {t.address, t.asleep | (bus ? kCommit : 0)};
        out.waking[at] = {t.address, awake | (bus ? kCommit : 0)};
        if (at == out.count) ++out.count;
        ++out.taken, ++in;
    }
    return in;
}

// The memory's clock as the witness: the base request, STANDING, asleep, and RAISED awake. It is in the lists already when its driver's request is known.
inline bool witness(uint32_t address, uint32_t standing, uint32_t raised, Lists &out)
{
    unsigned at = 0;
    while (at < out.count && out.waking[at].address != address) ++at;
    if (!address || at >= kMost) return false;
    out.asleep[at] = {address, standing};
    out.waking[at] = {address, raised};
    if (at == out.count) ++out.count;
    return true;
}
enum class Said : uint8_t { Unclear, Sent, Nothing };                   // Unclear: it ran fast before, or its clock cannot be read
constexpr uint32_t kSlow = 2600, kFast = 3000;                          // MHz: the base asks for 547, the raised word for 3187
constexpr Said said(uint32_t before, uint32_t after) { return !before || !after || before > kSlow ? Said::Unclear : after >= kFast ? Said::Sent : Said::Nothing; }

// Buses first, one clock domain after the other, and only a domain's last one commits: that is when the controller works the domain out anew. SN0 to SN5 are one,
// SH0, SH1 and SH5 another. Android's driver does the same on this chip ("SH1 20000001, SH0 60fe1082"). Each used to commit by itself here, so on the way back a
// domain was worked out up to four times while nothing else stood yet. A domain does not go on in the next slot. nullptr, or why it cannot be done.
struct Domains {uint8_t of[QCOM_RPMH_BUSES];};
inline const char *arrange(Lists &l, const Domains &domains, unsigned commands)
{
    constexpr uint32_t kSupply = 0x100;                                 // after all the buses, in the order they came
    const auto rank = [&](unsigned i) -> uint32_t {
        const uint32_t address = l.waking[i].address, number = (address & 0xffff) / 4;
        return (address >> 16 & 7) != kBus ? kSupply : number < QCOM_RPMH_BUSES ? domains.of[number] : uint32_t(QCOM_RPMH_NO_DOMAIN);
    };
    for (unsigned i = 1; i < l.count; ++i)
        for (unsigned j = i; j && rank(j - 1) > rank(j); --j) {
            const Request asleep = l.asleep[j], waking = l.waking[j];
            l.asleep[j] = l.asleep[j - 1], l.waking[j] = l.waking[j - 1];
            l.asleep[j - 1] = asleep, l.waking[j - 1] = waking;
        }
    unsigned buses = 0;
    for (; buses < l.count && rank(buses) != kSupply; ++buses) {
        const uint32_t mine = rank(buses);
        const bool last = mine == QCOM_RPMH_NO_DOMAIN || buses + 1 == l.count || rank(buses + 1) != mine;       // of a bus whose domain nobody knows: by itself
        uint32_t &asleep = l.asleep[buses].value, &waking = l.waking[buses].value;
        asleep = last ? asleep | kCommit : asleep & ~kCommit;
        waking = last ? waking | kCommit : waking & ~kCommit;
    }
    return buses > commands ? "more buses than a slot has room for" : nullptr;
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

// nullptr: both lists are in place, in the controller's order. Else why not, and then both are empty, or as somebody else left them.
template <typename Rsc> const char *fill(const Rsc &rsc, Lists &lists, const Domains &domains)
{
    const unsigned count = lists.count;
    const uint32_t config = rsc.rd(0x0c), slots = config >> 12 & 0x3f, commands = config >> 27 & 0x1f;                 // drv 2's share
    if (slots < kEnd || slots > 16 || !commands || commands > kPerSlot) return "the controller has not the slots we know";
    if (!count) return "no request of ours to put there";
    if (count > commands * kEach) return "more requests than a list has room for";
    if (const char *wrong = arrange(lists, domains, commands)) return wrong;
    const QcomRscLayout l = qcom_rsc_layout(rsc.rd(0));
    for (uint32_t slot = 0; slot < kRunning; ++slot) {
        const uint32_t base = kSlotsAt + l.tcs_stride * slot;
        if (!(rsc.rd(base + l.status) & 1) || rsc.rd(base + l.cmd_enable)) return "a request is still under way";
    }
    for (uint32_t slot = kSleeping; slot < kEnd; ++slot)
        if (rsc.rd(kSlotsAt + l.tcs_stride * slot + l.cmd_enable)) return "somebody else's requests are in them";
    bool whole = true;
    for (unsigned half = 0; half < 2; ++half) {
        const Request *list = half ? lists.waking : lists.asleep;
        for (unsigned c = 0; c < count; ++c) {
            const uint32_t at = kSlotsAt + l.tcs_stride * ((half ? kWaking : kSleeping) + c / commands) + l.cmd_stride * (c % commands);
            rsc.wr(at + l.cmd_msgid, kWrite | (half ? kAnswer : 0));    // nobody is there to hear an answer when the last core has gone
            rsc.wr(at + l.cmd_addr, list[c].address);
            rsc.wr(at + l.cmd_data, list[c].value);
            whole = whole && rsc.rd(at + l.cmd_addr) == list[c].address && rsc.rd(at + l.cmd_data) == list[c].value;
        }
    }
    const auto on = [&](uint32_t first) {
        bool good = true;
        for (unsigned done = 0, slot = first; done < count; done += commands, ++slot) {
            const uint32_t at = kSlotsAt + l.tcs_stride * slot + l.cmd_enable, bits = (1u << (count - done < commands ? count - done : commands)) - 1;
            rsc.wr(at, bits);
            good = good && rsc.rd(at) == bits;
        }
        return good;
    };
    whole = whole && on(kWaking) && on(kSleeping);                      // never the list that takes away without the one that gives back
    if (whole) return nullptr;
    (void)clear(rsc, l);
    return "they do not read back as written";
}

// One bit for each command of a list, whose first slot is FIRST, that has the MARK in its status.
template <typename Rsc> uint32_t marked(const Rsc &rsc, uint32_t first, unsigned count, uint32_t mark)
{
    const QcomRscLayout l = qcom_rsc_layout(rsc.rd(0));
    const uint32_t commands = rsc.rd(0x0c) >> 27 & 0x1f;
    uint32_t bits = 0;
    for (unsigned c = 0; commands && c < count; ++c)
        bits |= uint32_t((rsc.rd(kSlotsAt + l.tcs_stride * (first + c / commands) + l.cmd_stride * (c % commands) + l.cmd_status) & mark) != 0) << c;
    return bits;
}

}  // namespace baldur_lists
