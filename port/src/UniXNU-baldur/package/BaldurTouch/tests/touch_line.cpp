// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of TouchLine.h with TouchLatch.h: a controller that reports every 4.17 ms while a finger moves, an interrupt that arrives a little later, and a driver
// that waits for it. The clock stands in the pin's accessors, so an announcement can come between any two steps of either side.
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include "../TouchLine.h"
using namespace baldur_touch;

enum Kind { Good, Mute, Storm, Silent, SilentAtRest, Unused };        // Mute: the bit without an interrupt. Silent: from half way, with a finger down or with none,
                                                                      // the controller announces nothing.

struct World {
  const Kind kind;
  const unsigned seconds = 60;
  Line line;
  Latch latch;
  uint64_t us = 0, nextUs = 0, ringAt = 0, bornUs = 0;                // ringAt: when the interrupt arrives, 0 none
  uint32_t content = 0, known = 0, turns = 0, worstUs = 0, late = 0, rings = 0;
  bool bit = false, masked = false, on = false, storm = false, inRing = false;

  explicit World(Kind k) : kind(k) {}
  bool touching(uint64_t at) const { return !((at / 1070000) & 1); }  // about a second with a moving finger, then as long with none

  struct Pin {
    World &w;
    bool set() const { w.pass(1); return w.bit; }
    void clear() const { w.bit = false; w.pass(1); }
    void pause() const { w.pass(20); }
  };

  void pass(uint64_t by)
  {
    for (const uint64_t end = us + by; us < end; ++us) {
      if (us >= nextUs) {
        nextUs = us + 4170;
        if (touching(us)) {
          if (++content == known + 1) bornUs = us;
          if (us < (kind == Silent ? 30000000u : kind == SilentAtRest ? 29500000u : ~0u)) {
            bit = true;
            if (kind != Mute && !ringAt) ringAt = us + 1 + unsigned(rand() % 15);
          }
        }
      }
      if (kind == Storm && !ringAt) ringAt = us + 1;                  // another pin holds the line up
      if (ringAt && us >= ringAt && on && !masked && !inRing) {
        ringAt = 0, inRing = true, ++rings;
        if (line.rings(Pin {*this}, us / 1000) == Line::Ring::TooMany) masked = storm = true;
        inRing = false;
        if (bit && !ringAt) ringAt = us + 1;                          // level: still up
      }
    }
  }

  void run()
  {
    latch.possible = true;
    on = kind != Unused;
    if (on) latch.restMs = Line::kRestMs;
    bool busy = false;
    while (us < seconds * 1000000ull) {
      ++turns;
      if (on && (storm || latch.ended)) on = false, latch.restMs = Latch::kRestMs;
      bool dead = false;
      const bool fired = line.announced(Pin {*this}, on, dead);
      if (dead) on = false, latch.restMs = Latch::kRestMs;
      if (!latch.look(fired, busy, us / 1000)) {
        if (!on) { pass(busy ? 1000 : 4000); continue; }
        const uint64_t end = us + 1000 * latch.rest(busy, us / 1000);
        while (us < end && !line.waiting() && !storm) pass(1);
        continue;
      }
      const uint32_t got = content;
      busy = touching(us);
      pass(140);
      latch.result(fired, got != known);
      if (got != known) {
        const uint32_t waited = uint32_t(us - bornUs);
        if (waited > worstUs) worstUs = waited;
        if (waited > 6000) ++late;
        known = got;
        if (content != known) bornUs = nextUs - 4170;
      }
      if (!on || (!latch.believed && busy)) pass(busy ? 1000 : 4000);
    }
  }
};

int main()
{
  static_assert(ringing(0x75c) == 0x357 && ringing(0x742) == 0x357, "rising edge, kept, on, ours; what else is set stays");
  static_assert(ringing(0) == 0x317, "from nothing");
  static_assert(Line::kRestMs <= 250, "a touch that nobody announced waits no longer than that");
  uint32_t looked = 0;
  const struct { Kind kind; const char *name; } all[] = {{Unused, "not used"}, {Good, "good line"}, {Mute, "mute line"}, {Storm, "does not stop"}, {Silent, "goes silent"}, {SilentAtRest, "silent at rest"}};
  for (const auto &a : all) {
    World w(a.kind);
    w.run();
    printf("%-14s on %d, believed %d, %u turns a second, %u rings (%u ours, %u others), worst delay %u us, %u late\n", a.name, w.on, w.latch.believed, w.turns / 60,
           w.rings, w.line.ours, w.line.others, w.worstUs, w.late);
    if (a.kind == Unused) looked = w.turns, assert(!w.rings && w.latch.believed);
    if (a.kind == Good) assert(w.on && w.latch.believed && !w.latch.missed && !w.late && w.worstUs < 4600 && w.turns < looked * 2 / 3 && !w.line.mute);
    if (a.kind == Mute) assert(!w.on && w.latch.believed && w.late <= 3);                       // and then as without the line
    if (a.kind == Storm) assert(!w.on && w.masked && w.rings <= Line::kMost + 1 && !w.late);
    if (a.kind == SilentAtRest) assert(w.worstUs > 20000);                                       // a touch that nobody announced was found by the look now and then
    if (a.kind == Silent || a.kind == SilentAtRest) assert(!w.on && w.latch.ended && w.worstUs < 1000 * Line::kRestMs + 5000 && w.late <= Latch::kDoubts + 3);
  }
  // The driver looks while the interrupt is on its way, every time: that is no mute line, and nothing is taken twice or lost.
  World race(Good);
  race.on = true, race.nextUs = ~0ull;
  for (unsigned n = 0; n < 10; ++n) {
    bool dead = false;
    race.bit = true, race.ringAt = race.us + 10;
    assert(race.line.announced(World::Pin {race}, true, dead) && !dead);
    race.pass(100);
    assert(!race.line.announced(World::Pin {race}, true, dead) && !dead);
  }
  assert(race.rings == 10 && race.line.ours == 10 && !race.line.others);
  // Nobody touches it, everything proved: only the look for a lost firmware is left.
  World w(Good);
  w.latch.possible = w.latch.believed = w.on = true, w.latch.restMs = Line::kRestMs, w.nextUs = ~0ull;
  uint32_t turns = 0;
  for (; w.us < 60000000ull; ++turns) {
    bool dead = false;
    if (!w.latch.look(w.line.announced(World::Pin {w}, true, dead), false, w.us / 1000)) w.pass(1000 * w.latch.rest(false, w.us / 1000));
    else w.pass(140);
  }
  printf("untouched      %u turns a second\n", turns / 60);
  assert(turns / 60 <= 10);
  puts("touch line: all right");
}
