// SPDX-License-Identifier: BSD-2-Clause-Patent
// The menu's side of a switch in the running kernel: the sysctl debug.NAME (package/BaldurPlatform/BaldurSwitch.h), which takes a number from root
// and from the user at the screen.
#pragma once
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/sysctl.h>

// What it is at now, or -1: this kernel has no such switch, or it says something above `highest`.
static inline int kernel_switch(const char *name, uint32_t highest) {
    char full[64];
    uint32_t now = 0;
    size_t bytes = sizeof now;
    snprintf(full, sizeof full, "debug.%s", name);
    return sysctlbyname(full, &now, &bytes, NULL, 0) || bytes != sizeof now || now > highest ? -1 : (int)now;
}
// 0, or why not.
static inline int kernel_switch_set(const char *name, uint32_t wanted) {
    char full[64];
    snprintf(full, sizeof full, "debug.%s", name);
    return sysctlbyname(full, NULL, NULL, &wanted, sizeof wanted) ? errno : 0;
}
