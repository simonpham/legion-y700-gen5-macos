// SPDX-License-Identifier: BSD-2-Clause-Patent
// The camera's LED as a torch (package/BaldurTorch): 0 off, 1 low, 2 middle, 3 high. The kernel has the switch only when it found the LED and may
// use it.
#pragma once
#include "KernelSwitch.h"

enum { kTorchLevels = 4 };
// What it is at now (the kernel also switches it off by itself), or -1: no torch.
static inline int torch_level(void) { return kernel_switch("baldur_torch", kTorchLevels - 1); }
// 0, or why not: EAGAIN with a dark panel, EIO when the PMIC reports a fault.
static inline int torch_set(int level) { return kernel_switch_set("baldur_torch", (uint32_t)level); }
