// SPDX-License-Identifier: BSD-2-Clause-Patent
// How wide the apps SMMU's addresses are: it says so itself (IDR2), and a context bank of 64-bit tables has to be told the same (TCR2.PASize). A width the
// block does not have is not ours to ask for (Arm SMMUv2, SMMU_CBn_TCR2): on the SM8850 it has 36 bits, and a bank told 40 does not keep that. MiaM1ku found it with
// a monitor that stayed black (Y700-5th-Gen-macOS, issue 80, cd3b8d3; the same tablet); Linux's arm_smmu_init_context_bank takes the word from IDR2 too.
#pragma once
#include <stdint.h>

namespace baldur_smmu {

constexpr uint32_t kIdr2 = 0x28;                        // global page 0: bits 4-7 the output width, bit 12 64-bit tables of 4 KiB pages
constexpr uint32_t kSmallPages = 1u << 12, kSignBit = 7u << 15;     // TCR2.SEP 7: the sign bit is the one upstream, for input addresses above bit 31
constexpr unsigned kWidths[] = {32, 36, 40, 42, 44, 48};

constexpr uint32_t widthCode(uint32_t idr2) { const uint32_t code = idr2 >> 4 & 15; return code < 6 ? code : 5; }
constexpr unsigned addressBits(uint32_t idr2) { return idr2 & kSmallPages ? kWidths[widthCode(idr2)] : 0; }
// The block has our kind of table and can reach this one.
constexpr bool reaches(uint32_t idr2, uint64_t table) { return addressBits(idr2) && table && !(table & 0xfff) && !(table >> addressBits(idr2)); }
constexpr uint32_t tcr2(uint32_t idr2) { return widthCode(idr2) | kSignBit; }

static_assert(addressBits(0x5211) == 36 && tcr2(0x5211) == (1u | 7u << 15));      // the SM8850's word, as the tablet's log has it
static_assert(reaches(0x5211, 0x8e84b2000) && !reaches(0x5211, 0x1000000000) && !reaches(0x5211, 0x8e84b2800) && !reaches(0x0211, 0x8e84b2000));

}
