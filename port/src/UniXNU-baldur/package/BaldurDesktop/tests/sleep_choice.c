// SPDX-License-Identifier: BSD-2-Clause-Patent
// The owner's choice of when a closed tablet sleeps, against a kernel whose switch comes late, never, or refuses: clang -I../menu -o /tmp/t sleep_choice.c && /tmp/t
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
static int fake(const char *name, void *old, size_t *oldBytes, void *new, size_t newBytes);
#define sysctlbyname fake
#include "SleepChoice.h"

static uint32_t at = 60;
static int there, refuses, sets, bad;
static int fake(const char *name, void *old, size_t *oldBytes, void *new, size_t newBytes) {
    if (!there || strcmp(name, "debug.baldur_sleep_after")) return errno = ENOENT, -1;
    if (old) memcpy(old, &at, 4), *oldBytes = 4;
    if (!new) return 0;
    ++sets;
    if (newBytes != 4 || refuses) return errno = refuses ? refuses : EINVAL, -1;
    memcpy(&at, new, 4);
    return 0;
}
static void is(const char *what, long got, long want) { if (got != want) printf("BAD %s: %ld instead of %ld\n", what, got, want), ++bad; }

int main(void) {
    is("never chosen, no switch yet", sleep_told(-1, 10), true);
    there = 1;
    is("never chosen", sleep_told(-1, 10), true), is("the boot line's stays", at, 60), is("nothing was told", sets, 0);
    is("a number from elsewhere", sleep_told(kSleepLongest + 1L, 10), true), is("is not told", sets, 0);

    there = 0;
    is("chosen, no switch yet", sleep_told(0, 10), false), is("still none", sleep_told(0, kSleepSwitchBy - 1), false);
    is("a kernel without it: enough", sleep_told(0, kSleepSwitchBy), true), is("the menu hides it", sleep_after(), -1);
    there = 1;
    is("now it is there", sleep_told(0, 40), true), is("never, as chosen", at, 0), is("told once", sets, 1), is("the menu shows never", sleep_after(), 0);

    refuses = EPERM;
    is("refused", sleep_told(600, 40), false), is("nothing changed", at, 0);
    refuses = 0;
    is("then taken", sleep_told(600, 45), true), is("ten minutes", at, 600);

    int never = 0, longest = 0;
    for (int i = 0; i < kSleepChoiceCount; ++i) {
        is("a choice", sleep_choose(kSleepChoices[i]), 0), is("is shown", sleep_after(), kSleepChoices[i]), is("and survives a restart", sleep_told((long)kSleepChoices[i], 30), true);
        never += kSleepChoices[i] == 0, longest |= kSleepChoices[i] > kSleepLongest;
    }
    is("one of them is never", never, 1), is("none is too long", longest, 0);
    puts(bad ? "FAILED" : "sleep choice: all passed");
    return bad != 0;
}
