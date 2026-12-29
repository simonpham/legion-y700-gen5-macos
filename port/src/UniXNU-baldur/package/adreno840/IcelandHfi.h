// SPDX-License-Identifier: BSD-2-Clause-Patent
// HFI startup tables for OPD2513's Adreno 840 GMU (verified against live.dts qcom,gpu-pwrlevels-1,
// qcom,gmu-freq-table, qcom,bus-table-ddr).
#ifndef ICELAND_HFI_H
#define ICELAND_HFI_H
#include <stdint.h>
#include "IcelandCmdDb.h"
#ifdef __cplusplus
extern "C" {
#endif
#define IHF_MSG_BW_TABLE 3
#define IHF_MSG_ACD 7
#define IHF_MSG_CLX 8
#define IHF_MSG_START 10
#define IHF_MSG_FEATURE_CTRL 11      // which, 1 (on), its value; before CORE_FW_START
#define IHF_MSG_CORE_FW_START 14
#define IHF_MSG_TABLE 15
#define IHF_MSG_GX_BW_PERF_VOTE 30
#define IHF_TABLE_GPU_PERF 1
#define IHF_TABLE_LIMITS 10
#define IHF_GPU_LEVELS 19
#define IHF_GMU_LEVELS 3
#define IHF_BWS 12
#define IHF_BCMS 3
#define IHF_PERF_WORDS (6 + 3 * IHF_GPU_LEVELS + 2 * IHF_GMU_LEVELS)
#define IHF_BW_WORDS 159
#define IHF_BCM_CMD(commit, valid, x, y) \
    (((uint32_t)(commit) << 30) | ((uint32_t)(valid) << 29) | (((uint32_t)(x) & 0x3fff) << 14) | ((uint32_t)(y) & 0x3fff))

struct ihf_level {uint32_t khz; uint16_t level; uint16_t bw;};
extern const struct ihf_level ihf_gpu_levels[IHF_GPU_LEVELS];
extern const struct ihf_level ihf_gmu_levels[IHF_GMU_LEVELS];
extern const uint32_t ihf_bw_kbps[IHF_BWS];

// The memory's performance mode (ACV) only from here on: what the A840 needs (Linux db6a2e4a7e, a8xx_catalog.c). It was asked for with every request of the GPU.
#define IHF_PERFMODE_KBPS 10687500u
enum {IHF_OK = 0, IHF_DB, IHF_GFX_LEVEL, IHF_GX_SECONDARY, IHF_MX_LEVEL, IHF_CX_LEVEL, IHF_CX_SECONDARY, IHF_BCM_AUX};
struct ihf_tables {
    int status, failed_level;
    uint32_t gx[IHF_GPU_LEVELS], dep[IHF_GPU_LEVELS], cx[IHF_GMU_LEVELS];
    uint32_t bcm_unit[IHF_BCMS], bcm_width[IHF_BCMS], bcm_vcd[IHF_BCMS];
    uint32_t ib[IHF_BWS][IHF_BCMS];
    uint32_t perf[IHF_PERF_WORDS];
    uint32_t bw[IHF_BW_WORDS];
    uint32_t perf_index, bw_index;
};
int ihf_build(const struct icd_result *db, struct ihf_tables *t);

// What Android's driver gives this chip against more current than its supplies can deliver (KGSL adreno-gpulist.h, gen8_2_1: ADRENO_ACD, ADRENO_BCL, ADRENO_CLX;
// Linux a8xx_catalog.c, a840: "required to limit the peak current consumption to avoid HW spec violation on GX/MX rails").
//   ACD  the clock follows a dip of the voltage; a value for each speed from 282 MHz on, from this tablet's device tree (qcom,acd-level)
//   BCL  the battery's current limit: three signals of the power chips, each throttles further
//   CLX  the current limits of both supplies, with IFF and PCLX: how long, how far, how many mA
enum {IHF_FEATURE_IFPC = 9, IHF_FEATURE_BCL = 11, IHF_FEATURE_ACD = 12, IHF_FEATURE_CLX = 21, IHF_FEATURE_IFF_PCLX = 32};
#define IHF_BCL_DATA (62u << 15 | 75u << 8 | 83u << 1 | 1u)
#define IHF_ACD_WORDS 68                // version, a bit for each speed that has a value, 1, how many; the values, slowest first, room for 64
#define IHF_CLX_WORDS 13                // version; for GX and MX six words each
#define IHF_LIMITS_WORDS 36             // 0, IHF_TABLE_LIMITS, 4, 8; four limits of eight words
extern const uint32_t ihf_acd_levels[IHF_GPU_LEVELS], ihf_clx[IHF_CLX_WORDS], ihf_limits[IHF_LIMITS_WORDS];
// levels: how many speeds the GMU was given, with the first, which is off (ihf_tables.perf[2]).
void ihf_acd(unsigned levels, uint32_t out[IHF_ACD_WORDS]);
#ifdef __cplusplus
}
#endif
#endif
