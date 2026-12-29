// SPDX-License-Identifier: BSD-2-Clause-Patent
// kernel_switches.cpp reads the menu's list next to the mocked kernel, where the user's sysctlbyname does not exist.
#pragma once
#include <stddef.h>
static inline int no_sysctl(const char *, void *, size_t *, void *, size_t) { return -1; }
