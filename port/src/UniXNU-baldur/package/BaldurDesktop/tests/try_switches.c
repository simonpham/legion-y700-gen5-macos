// SPDX-License-Identifier: BSD-2-Clause-Patent
// The menu's "Try Out" against a kernel that has each switch, has none, refuses, or was set by hand: clang -I../menu -o /tmp/t try_switches.c && /tmp/t
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
static int fake(const char *name, void *old, size_t *oldBytes, void *new, size_t newBytes);
#define sysctlbyname fake
#include "TrySwitches.h"

static uint32_t at[kTryCount];
static int there = 1, refuses, bad;
static int fake(const char *name, void *old, size_t *oldBytes, void *new, size_t newBytes) {
    int i = 0;
    while (i < kTryCount && (strncmp(name, "debug.", 6) || strcmp(name + 6, kTrySwitches[i].name))) ++i;
    if (i == kTryCount || !there) return errno = ENOENT, -1;
    if (old) memcpy(old, &at[i], 4), *oldBytes = 4;
    if (!new) return 0;
    if (newBytes != 4 || refuses) return errno = refuses ? refuses : EINVAL, -1;
    memcpy(&at[i], new, 4);
    return 0;
}
static void is(int i, const char *what, int got, int want) {
    if (got != want) { printf("BAD %s, %s: %d instead of %d\n", kTrySwitches[i].name, what, got, want); ++bad; }
}
int main(void) {
    for (int i = 0; i < kTryCount; ++i) {
        const struct TrySwitch *s = &kTrySwitches[i];
        at[i] = s->off;
        is(i, "at the start", try_state(i), 0);
        is(i, "on", try_set(i, 1), 0), is(i, "number of on", (int)at[i], s->on), is(i, "shown on", try_state(i), 1);
        refuses = EPERM;
        is(i, "refused", try_set(i, 0), EPERM), is(i, "stays on", try_state(i), 1);
        refuses = 0;
        is(i, "off", try_set(i, 0), 0), is(i, "number of off", (int)at[i], s->off), is(i, "shown off", try_state(i), 0);
        there = 0;
        is(i, "none in this kernel", try_state(i), -1), is(i, "setting none", try_set(i, 1), ENOENT);
        there = 1;
        for (int j = 0; j < i; ++j) is(i, "a name used twice", !strcmp(s->name, kTrySwitches[j].name), 0);
    }
    puts(bad ? "FAILED" : "try switches: all passed");
    return bad != 0;
}
