// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of TouchLatch.h: a controller that reports every 4.17 ms while a finger moves, a loop that looks every millisecond (every 4 without one).
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include "../TouchLatch.h"
using namespace baldur_touch;

enum Pin { Good, Dead, Stuck, DiesLater };
struct Outcome { Latch latch; uint32_t late = 0, worstUs = 0, reports = 0; };

// `seconds` of alternating 1 s with a moving finger and 1 s with none; a look costs nothing, a read 140 us. Whether a finger is there the loop knows from its last read.
static Outcome run(Pin pin, unsigned seconds, bool touched = true)
{
  Outcome o;
  o.latch.possible = true;
  uint32_t content = 0, known = 0;
  uint64_t bornUs = 0, nextUs = 0;
  bool bit = false, busy = false;
  auto until = [&](uint64_t us) {                                    // what the controller does meanwhile
    for (; nextUs <= us; nextUs += 4170) {
      if (!touched || ((nextUs / 1000000) & 1)) continue;            // nobody touches it
      ++content;
      ++o.reports;
      if (content == known + 1) bornUs = nextUs;
      if (pin == Good || (pin == DiesLater && nextUs < seconds * 500000ull)) bit = true;
    }
  };
  for (uint64_t us = 0; us < seconds * 1000000ull;) {
    until(us);
    const bool fired = pin == Stuck || bit;
    bit = false;
    if (o.latch.look(fired, busy, us / 1000)) {
      const uint32_t got = content;                                  // sampled as the read begins; a pulse during it stays in the bit
      busy = touched && !((us / 1000000) & 1);
      us += 140;
      until(us);
      o.latch.result(fired, got != known);
      if (got != known) {
        const uint32_t waited = uint32_t(us - bornUs);
        if (waited > o.worstUs) o.worstUs = waited;
        if (waited > 6000) ++o.late;
        known = got;
      }
    }
    us += (busy ? 1000 : 4000) + unsigned(rand() % 60);
  }
  return o;
}

int main()
{
  static_assert(latching(0x3c0) == 0x3dc && !(latching(0xffffffff) & 3), "no interrupt, both edges");
  const struct { Pin pin; const char *name; } all[] = {{Good, "good pin"}, {Dead, "dead pin"}, {Stuck, "bit always set"}, {DiesLater, "dies half way"}};
  for (const auto &a : all) {
    const Outcome o = run(a.pin, 60);
    printf("%-15s believed %d ended %d, announced %u missed %u, %u reads %u spared, worst delay %u us, %u late of %u\n", a.name, o.latch.believed,
           o.latch.ended, o.latch.announced, o.latch.missed, o.latch.reads, o.latch.spared, o.worstUs, o.late, o.reports);
    if (a.pin == Good) assert(o.latch.believed && !o.latch.missed && o.latch.spared > o.latch.reads && !o.late && o.worstUs < 4600);
    if (a.pin == Dead) assert(!o.latch.believed && o.worstUs < 1000 * Latch::kUnprovenRestMs + 5000 && o.late <= 30);     // only how each of 30 touches begins
    if (a.pin == Stuck) assert(!o.latch.spared && o.worstUs < 4600);      // costs what it did before
    if (a.pin == DiesLater) assert(!o.latch.believed && o.latch.ended && o.latch.missed == Latch::kDoubts && o.worstUs < 1000 * Latch::kRestMs + 5000 && o.late <= 6);
  }
  // Nobody touches the tablet after its start, so nothing can be proved: it is not read 250 times a second for that.
  for (unsigned n = 0; n < 2; ++n) {
    const Pin pin = n ? Dead : Good;
    const Outcome o = run(pin, 60, false);
    printf("untouched       believed %d, %u reads a second\n", o.latch.believed, o.latch.reads / 60);
    assert(!o.latch.believed && !o.latch.ended && o.latch.reads / 60 <= 64);
  }
  puts("touch latch: all right");
}
