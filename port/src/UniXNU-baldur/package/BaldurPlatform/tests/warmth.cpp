// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of BaldurWarmth.h.
#include <cstdio>
#include <cstdlib>
#include "BaldurWarmth.h"
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)

int main()
{
    baldur_warmth::Warmth w, never;
    CHECK(w.of(-1000, 5) == 250 && w.of(-1000, 119) == 250);                // the start: no reading yet, no limit
    CHECK(w.of(318, 119) == 318 && w.of(-50, 130) == -50 && w.of(0, 130) == 0);
    CHECK(w.of(-1000, 60) == 425 && w.of(-1000, 200) == 425);               // the readings stop: held a little lower, however cool it was
    CHECK(w.of(330, 300) == 330);                                           // and they come back: at once as it is
    CHECK(w.of(451, 400) == 451 && w.of(-1000, 401) == 451 && w.of(-1000, 90000) == 451);   // stop while it is hot: the limit stays
    CHECK(w.of(400, 90001) == 400 && w.of(-1000, 90002) == 425);
    CHECK(never.of(-1000, 119) == 250 && never.of(-1000, 120) == 425 && never.of(-1000, 90000) == 425);    // a battery that never answers is not a cool one
    CHECK(never.of(290, 90001) == 290);
    std::puts("ok");
}
