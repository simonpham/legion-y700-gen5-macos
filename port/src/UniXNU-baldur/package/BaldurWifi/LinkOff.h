// SPDX-License-Identifier: BSD-2-Clause-Patent
// PCIe 0 and the radio behind it rest for a sleep of the tablet: link, chip, clocks and the vote for the way to the memory go. The registers of both ways, and the order of the way down. Every step
// leaves standing what the next one still needs; a register behind a clock or a domain that is gone would stop the machine.
// The two power domains stay on, as Linux has learned chip by chip (PWRSTS_RET_ON; gcc-sm8450, sm8550, sm8650, sc7280, eliza: switching them off "breaks the
// resume of PCIe controllers"): they go to retention by themselves when CX does. This chip's own table does not say so yet, and whether it is among them
// has not been tried here on its own.
// Order: Linux, pcie-designware-host.c (dw_pcie_suspend_noirq), pcie-qcom.c and phy-qcom-qmp-pcie.c; bits and domains: gcc-kaanapali.c.
#pragma once
#include <stdint.h>
#include "ClockVotes.h"

namespace baldur_link {

enum Area : unsigned {Votes, Gcc, Tcsr, Parf, Phy, Dbi, Atu};
enum Line : unsigned {ChipEnable, EndpointReset};               // WLAN_EN; PERST#, low = in reset

// Offsets in GCC + 0x52000: what the application processor votes for.
constexpr uint32_t kVotesA = 0x000, kMemoryClocks = 1u << 12 | 1u << 19, kVotesABits = kMemoryClocks | 1u << 22;     // aggre noc, ddrss qtb; phy rchng
constexpr uint32_t kVotesB = 0x008, kVotesBBits = 0x6f, kPipeVote = 1u << 4;            // slave, master, cfg, aux, slave q2a, cnoc sf
constexpr uint32_t kVotesC = 0x018, kVotesCBits = 1u << 31;                             // phy aux
constexpr uint32_t kDomainVotes = 0x14c, kDomainVoteBits = 1u << 0 | 1u << 2;           // set = collapse: PCIe 0, its PHY
// Offsets in GCC + 0x6b000.
constexpr uint32_t kCoreDomain = 0x0004, kPhyDomain = 0x1000, kOwnSwitch = 1u << 0, kPipeSource = 0x090;          // own switch: set = collapse
constexpr uint32_t kReferenceClock = 0x44;                                              // TCSR: PCIe 0 reference, bit 0
constexpr uint32_t kParfPhyCtrl = 0x040, kParfLtssm = 0x1b0;
constexpr uint32_t kPhyPowerDown = 0x1440, kPhySoftReset = 0x1400, kPhyStart = 0x1444;
constexpr uint32_t kElbiControl = 0xf24, kElbiTurnOff = 1u << 4;                        // pcie-qcom.c: ELBI_SYS_CTRL, PME_TURNOFF_MSG
constexpr uint32_t kStateL2 = 0x15, kStateL0 = 0x11, kStateDetectWait = 0x06;                            // pcie-designware.h: enum dw_pcie_ltssm

// Board: read(Area, at), write(Area, at, value), line(Line, high), memoryPath(on) (the vote for the way from PCIe to the memory), wait(microseconds).
// What stays for a test, to find what the way back needs: the way to the memory, the clocks towards it, the chip's own switch.
enum Keep : uint32_t {KeepPath = 1, KeepMemoryClocks = 2, KeepChip = 4};

template <class Board> class LinkOff {
    Board &board_;
    void set(Area area, uint32_t at, uint32_t bits) { board_.write(area, at, board_.read(area, at) | bits); }
    void clear(Area area, uint32_t at, uint32_t bits) { board_.write(area, at, board_.read(area, at) & ~bits); }
    void unvote(uint32_t at, uint32_t bits)
    {
        const BaldurClockVotes turn;                            // the other drivers' votes are in the same words
        clear(Votes, at, bits);
    }

public:
    uint32_t state = 0, polls = 0;
    bool restedFirst = false, votesGone = false;
    explicit LinkOff(Board &board) : board_(board) {}

    // The endpoint is quiet: no bus master, no message on its way. up: its link stands.
    bool run(bool up, uint32_t keep = 0)
    {
        const uint32_t votesA = keep & KeepMemoryClocks ? kVotesABits & ~kMemoryClocks : kVotesABits;
        if (up) {                                               // both ends agree to L2; no answer is not a fault
            board_.write(Dbi, kElbiControl, kElbiTurnOff);
            for (; polls < 10; ++polls) {
                state = board_.read(Parf, kParfLtssm) & 0x3fu;
                if (state == kStateL2 || state <= kStateDetectWait) break;
                board_.wait(1000);
            }
            restedFirst = state == kStateL2;
            board_.write(Dbi, kElbiControl, 0);                 // an order that is still there goes out over the next link
        }
        clear(Parf, kParfLtssm, 1u << 8);
        board_.write(Atu, 0x204, 0);
        board_.write(Atu, 0x004, 0);
        board_.line(EndpointReset, false);
        board_.wait(1000);
        if (!(keep & KeepChip)) board_.line(ChipEnable, false);

        board_.write(Gcc, kPipeSource, (board_.read(Gcc, kPipeSource) & ~3u) | 2u);     // the crystal, before the PHY's own clock ends
        board_.write(Phy, kPhyStart, 0);
        set(Phy, kPhySoftReset, 1u);
        board_.write(Phy, kPhyPowerDown, 0);
        set(Parf, kParfPhyCtrl, 1u);

        unvote(kVotesB, kVotesBBits | kPipeVote);
        unvote(kVotesA, votesA);
        unvote(kVotesC, kVotesCBits);
        votesGone = !(board_.read(Votes, kVotesB) & (kVotesBBits | kPipeVote)) && !(board_.read(Votes, kVotesA) & votesA) &&
                    !(board_.read(Votes, kVotesC) & kVotesCBits);
        board_.wait(10);
        clear(Tcsr, kReferenceClock, 1u);
        if (votesGone && !(keep & KeepPath)) board_.memoryPath(false);      // somebody else's write brought a clock back: its way stays
        return votesGone;
    }
};

}  // namespace baldur_link
