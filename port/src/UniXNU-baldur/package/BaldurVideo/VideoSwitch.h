/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* The decoder's switches that can be turned while macOS runs: kept in BaldurVideo.cpp, published by VideoSwitch.cpp. */
#pragma once
#include <stdint.h>

enum { BALDUR_VIDEO_WATCH, BALDUR_VIDEO_SWITCHES };

extern "C" uint32_t baldur_video_switch(uint32_t which);
extern "C" void baldur_video_switch_set(uint32_t which, uint32_t value);
extern "C" void baldur_video_switches(void);
extern "C" unsigned baldur_video_queues(uint32_t *out, unsigned room);
extern "C" uint32_t baldur_video_bank(void);
extern "C" void baldur_video_watch(uint32_t on);                /* VideoWatch.cpp */
