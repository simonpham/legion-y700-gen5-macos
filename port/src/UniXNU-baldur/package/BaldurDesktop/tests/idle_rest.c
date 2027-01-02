// SPDX-License-Identifier: BSD-2-Clause-Patent
// When a tablet that nobody touches goes dark and lets macOS's display sleep: clang -I../menu -o /tmp/t idle_rest.c && /tmp/t
#include <stdio.h>
#include "IdleRest.h"

static int bad;
static void is(const char *what, long got, long want) {
    if (got != want) { printf("BAD %s: %ld instead of %ld\n", what, got, want); ++bad; }
}
// The app's timer from `from` to `to` seconds without a touch; how often the display was sent to sleep, and when first. It sleeps if `obeys`.
struct Run { struct IdleRest r; bool dark, asleep; int asked; double first; };
static void run(struct Run *s, double from, double to, long minutes, bool plays, bool monitor, bool obeys) {
    for (double t = from; t < to; t += s->dark ? 0.5 : 5) {
        s->dark = idle_dark(s->dark, t, minutes, plays);
        if (!idle_rests(&s->r, 1000 + t, s->dark, t, minutes, s->asleep, plays || monitor)) continue;
        if (!s->asked++) s->first = t;
        s->asleep = obeys;
    }
}
int main(void) {
    struct Run s = {0};
    run(&s, 0, 300, 5, false, false, true);
    is("lit for five minutes", s.dark, false);
    run(&s, 300, 600, 5, false, false, true);
    is("then dark", s.dark, true);
    is("and not locked for five more", s.asked, 0);
    run(&s, 600, 7200, 5, false, false, true);
    is("then asleep, asked once", s.asked, 1);
    is("ten minutes after the last touch", s.first >= 600 && s.first <= 611, true);

    s.asleep = false;                       // a message wakes it
    run(&s, 7200, 7209, 5, false, false, true);
    is("a message can be read", s.asked, 1);
    run(&s, 7209, 9000, 5, false, false, true);
    is("asleep again after it", s.asked, 2);
    is("a touch: lit", idle_dark(s.dark, 0.2, 5, false), false);
    is("and awake", idle_rests(&s.r, 9999, false, 0.2, 5, false, false), false);

    s = (struct Run){0}, run(&s, 0, 9000, 5, true, false, true);
    is("a film: lit", s.dark, false);
    is("a film: awake", s.asked, 0);
    s = (struct Run){0}, run(&s, 0, 400, 5, false, false, true), run(&s, 400, 9000, 5, true, false, true);
    is("music with pictures that starts in the dark: the panel stays dark", s.dark, true);
    is("and macOS's display awake", s.asked, 0);
    run(&s, 9000, 9100, 5, false, false, true);
    is("it ends: asleep", s.asked, 1);
    s = (struct Run){0}, run(&s, 0, 9000, 5, false, true, true);
    is("a monitor: only the panel", s.dark && !s.asked, true);
    s = (struct Run){0}, run(&s, 0, 9000, 0, false, false, true);
    is("never dark: never asleep", s.dark || s.asked, false);
    s = (struct Run){0}, run(&s, 0, 660, 5, false, false, false);
    is("a display that does not sleep is asked every ten seconds, not twice a second", s.asked, 5);

    struct IdleClose c = {0};
    int closes = 0;
    double first = 0;
    for (double t = 0; t < 2400; t += 0.5) if (idle_closes(&c, 1000 + t, t >= 300, t, 5, true) && !closes++) first = t;
    is("closes half an hour after it went dark", (long)first, 300 + 1800);
    is("and looks every half minute", closes, 10);
    is("a touch: not", idle_closes(&c, 4000, false, 0.2, 5, true), false);
    is("and the time begins anew", idle_closes(&c, 4001, true, 301, 5, true), false);
    is("nobody wants it: never", idle_closes(&c, 9000, true, 9000, 5, false), false);
    is("a lit tablet: never", idle_closes(&c, 9000, false, 9000, 5, true), false);
    puts(bad ? "FAILED" : "idle rest: all passed");
    return bad != 0;
}
