// SPDX-License-Identifier: BSD-2-Clause-Patent
// When Y700.app puts macOS's display to sleep because of the lid: clang -I../menu -o /tmp/t lid_rest.c && /tmp/t
#include <stdio.h>
#include "LidRest.h"

static int bad;
static struct LidRest r;
static void is(const char *what, bool alone, bool closed, bool monitor, enum LidWish want) {
    const enum LidWish got = lid_rest(&r, alone, closed, monitor);
    if (got != want) { printf("BAD %s: %d instead of %d\n", what, got, want); ++bad; }
}
int main(void) {
    is("open at the start", true, false, false, LidNothing);
    is("closed", true, true, false, LidSleep);
    is("told a second time", true, true, false, LidNothing);
    is("opened", true, false, false, LidWake);
    is("told a second time", true, false, false, LidNothing);
    is("closed with a monitor: work goes on there", true, true, true, LidNothing);
    is("the monitor is pulled", true, true, false, LidSleep);
    is("a monitor comes to a closed tablet", true, true, true, LidWake);
    is("opened with it", true, false, true, LidNothing);
    is("level 1, for a moment closed without its monitor", false, true, false, LidNothing);
    is("closed", true, true, false, LidSleep);
    is("the switch goes off while closed", false, true, false, LidWake);
    puts(bad ? "FAILED" : "lid rest: all passed");
    return bad != 0;
}
