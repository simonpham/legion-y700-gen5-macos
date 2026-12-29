// SPDX-License-Identifier: BSD-2-Clause-Patent
// The controller's announcement as an interrupt. The pin's latch (TouchLatch.h) spares most reads, but somebody has to look at it: the driver did so 209 times a
// second on a lit tablet that nobody touched (29 December 2026), each time with a timer that wakes one core and mostly a second one for the thread. The pin
// controller can tell instead. All its pins share one line, level triggered, up as long as an enabled pin has its status bit set.
//
// The bits are those of Linux (pinctrl-kaanapali.c, pinctrl-msm.c): the driver of this tablet's Android asks for the rising edge. The boot loader leaves the
// pin with nobody as its processor.
//
// The line can fail in two ways, and in both the driver goes back to looking at the pin: it is mute (the bit is set and nobody was told), or it does not stop
// (another pin's bit that nobody here clears). No kernel headers: tests/touch_line.cpp.
#pragma once
#include <stdint.h>
#include "TouchLatch.h"

namespace baldur_touch {

constexpr uint32_t kPinsLine = 32 + 208;                                            // device tree: pinctrl@f000000, SPI 208, level
constexpr uint32_t kIntRising = kIntPolarity | 1u << 2, kIntWho = 7u << 8, kIntHere = 3u << 8;
constexpr uint32_t ringing(uint32_t now) { return (now & ~(kIntDetection | kIntWho)) | kIntRising | kIntRaw | kIntHere | kIntEnable; }

struct Line {
  static constexpr uint32_t kMost = 5000;           // rings in a second, ours or not: the controller reports 240 times
  static constexpr uint32_t kMute = 3;              // announcements in a row that the driver found by itself
  static constexpr uint64_t kRestMs = 200;          // with this line, the controller is read so often without an announcement: only a lost firmware needs it

  uint32_t rung = 0;                                // announced and not yet taken by the driver
  uint32_t ours = 0, others = 0, mute = 0;
  uint64_t second = 0;
  uint32_t inSecond = 0;

  enum class Ring {Ours, Other, TooMany};

  // In the interrupt, for whichever pin. Pin: bool set() reads the status bit, void clear() clears it, void pause() lets an interrupt that is on its way arrive.
  // TooMany: it does not stop, the caller has to mask the line.
  template <class Pin> Ring rings(Pin &&pin, uint64_t nowMs)
  {
    if (nowMs / 1000 != second) second = nowMs / 1000, inSecond = 0;
    const bool mine = pin.set();
    if (mine) {
      pin.clear();
      ++ours, mute = 0;
      __atomic_store_n(&rung, 1u, __ATOMIC_SEQ_CST);
    } else {
      ++others;
    }
    return ++inSecond > kMost ? Ring::TooMany : mine ? Ring::Ours : Ring::Other;
  }
  bool waiting() const { return __atomic_load_n(&rung, __ATOMIC_SEQ_CST); }
  bool take() { return __atomic_exchange_n(&rung, 0u, __ATOMIC_SEQ_CST); }

  // The driver's side, before it reads the report (one that comes meanwhile stays announced): has the controller announced something since the last time?
  // on: the line is in use. dead: it was, and does not ring.
  template <class Pin> bool announced(Pin &&pin, bool on, bool &dead)
  {
    dead = false;
    const bool taken = on && take();
    if (!pin.set()) return taken;
    if (on) {
      pin.pause();
      if (!pin.set()) return take() || taken;
      dead = ++mute >= kMute;
    }
    pin.clear();
    return true;
  }
};

}  // namespace baldur_touch
