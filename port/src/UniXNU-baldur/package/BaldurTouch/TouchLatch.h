// SPDX-License-Identifier: BSD-2-Clause-Patent
// When the controller has to be read. Every read holds a processor for about 0.14 ms (67 bytes at 4.8 MHz), up to 900 times a second with a
// finger down and 250 times with none, and most of them bring what is known already. The controller announces a new report by a short pulse on
// its interrupt pin, too short to be seen by looking at the pin's level; but the pin controller can keep it: with the raw status enabled every
// edge sets a bit that stays until it is cleared, without an interrupt to anybody.
//
// That bit is believed only after it has proved itself on this very tablet, with a real finger: as long as it has not, everything is read as
// before. A report whose contents changed must have been announced. Afterwards the controller is still read now and then without an
// announcement, and changes found that way that nobody announced end the belief for good.
#pragma once
#include <stdint.h>

namespace baldur_touch {

// tlmm, each pin: +8 configuration, +0xc status (Linux: pinctrl-kaanapali.c)
constexpr uint32_t kPinInterrupt = 0x8, kPinStatus = 0xc;
constexpr uint32_t kIntEnable = 1u << 0, kIntPolarity = 1u << 1, kIntDetection = 3u << 2, kIntRaw = 1u << 4;
constexpr uint32_t latching(uint32_t now) { return (now & ~(kIntEnable | kIntPolarity)) | kIntDetection | kIntRaw; }     // both edges, kept, sent to nobody

struct Latch {
  static constexpr uint32_t kProof = 200;          // announced changes in all before it is believed
  static constexpr uint32_t kPardon = 100;         // one unannounced change among so many is let pass
  static constexpr uint32_t kDoubts = 3;           // unannounced changes in a row that end the belief
  static constexpr uint64_t kBusyMs = 8;           // read at least so often with a finger down (a resting one is told 60 times a second)
  static constexpr uint64_t kRestMs = 48;          // and with none: also how the driver learns that the firmware is gone
  // With no finger, before the pin has proved itself or failed: a touch waits for as long at the most, should the pin be mute. Without this a tablet that
  // nobody touches after its start is read 250 times a second for ever, because only fingers can bring the proof (29 December: 3,591 wake-ups a second).
  static constexpr uint64_t kUnprovenRestMs = 16;

  bool possible = false, believed = false, ended = false;
  uint32_t announced = 0, missed = 0, row = 0;     // changes
  uint32_t reads = 0, spared = 0;
  bool owed = false;                               // the last change was not announced yet: the pulse may have come just after the look
  uint64_t readAt = 0;
  uint64_t restMs = kRestMs;                       // TouchLine.h has a longer one

  // One look at the pin. `fired`: the bit was set (the caller has cleared it, before reading). `busy`: a finger or a pen is there, or something
  // else has to go on by itself. True: read now.
  bool look(bool fired, bool busy, uint64_t now)
  {
    if (owed) {
      owed = false;
      note(fired);
    }
    const bool read = fired || now - readAt >= least(busy);
    if (read) readAt = now, ++reads;
    else ++spared;
    return read;
  }

  // How long nobody has to look, unless there is an announcement.
  uint64_t rest(bool busy, uint64_t now) const
  {
    const uint64_t wait = least(busy), past = now - readAt;
    return past < wait ? wait - past : 1;
  }

  // What was read: is it something else than last time? Only good reports count.
  void result(bool fired, bool changed)
  {
    if (!possible || ended || !changed) return;
    if (fired) note(true);
    else owed = true;
  }

 private:
  uint64_t least(bool busy) const { return believed ? (busy ? kBusyMs : restMs) : busy || ended ? 0 : kUnprovenRestMs; }
  void note(bool yes)
  {
    if (ended) return;
    if (yes) ++announced, row = 0;
    else ++missed, ++row;
    if (!believed) {
      if (announced >= kProof && missed * kPardon <= announced) believed = true, row = 0;
      else if (announced + missed >= 20 * kProof) ended = true;                                   // it never will
    } else if (row >= kDoubts) {
      believed = false;
      ended = true;
    }
  }
};

}  // namespace baldur_touch
