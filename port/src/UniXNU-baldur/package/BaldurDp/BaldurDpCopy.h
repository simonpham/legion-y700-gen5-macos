// SPDX-License-Identifier: BSD-2-Clause-Patent
#pragma once
// Who copies macOS's picture into the monitor's buffer: the GPU's 2D engine (package/adreno840/BaldurGpuTurn.inc, the job that also turns the panel's
// pictures) with debug.baldur_dp_gpu=1, otherwise the processors, 33 MB a picture for a 4K monitor. A compressed picture (PackedPicture.h) is always the
// GPU's: the processors cannot read it. If its copy fails they get it unpacked.
//
// The GPU does its work in the order it was given, so a copy that is given behind WindowServer's drawing reads a finished picture. What it must
// never do is come late: on top of a newer picture in the same buffer. So as long as a copy's end has not been seen, nobody draws.
//
// Logic only: Io is BaldurDpDisplay.cpp's, or tests/copy.cpp's.
#include <stdint.h>

namespace baldur_dp_copy {

constexpr uint32_t kMostUs = 4000000;                               // a hang is found and the GPU restarted within 1.5 s; the family gives up after 5
constexpr uint32_t kSeen = 16, kEvery = 64;                         // pictures compared with what macOS drew: the first ones, then one in so many

struct State {                                                      // no initial values, see BaldurDpDisplay
    bool off;                                                       // never again: it cannot, or it was wrong
    bool late;                                                      // a copy whose end nobody has seen may still write
    uint32_t pictures, busy, lates, losts;                          // busy: not taken, the processors copied
    uint32_t packed;                                                // compressed pictures copied; not among pictures
};

enum Did {kCopied, kProcessors, kNobody};                           // kProcessors: they are to do it now; kNobody: the buffer is not ours yet
enum What {kNot, kRows, kPacked};                                   // kNot: the GPU is not to copy this one

// Io: state() 1 the last copy is done, 0 not yet, -1 lost; give() 0 taken, 1 not now, -1 never; wait(us) as state(); right() the buffer holds the picture.
template <class Io> Did byGpu(Io &io, State &s, What what)
{
    if (s.late) {
        if (io.wait(kMostUs) == 0) return kNobody;
        s.late = false;
    }
    if (what == kNot || (what == kRows && s.off)) return kProcessors;
    const int given = io.give();
    if (given) {
        if (given > 0) ++s.busy;
        else if (what == kRows) s.off = true;                       // for a compressed one it is only not now: the GPU's side knows when again
        return kProcessors;
    }
    const int end = io.wait(kMostUs);
    if (end == 0) {
        s.late = true;
        ++s.lates;
        return kNobody;
    }
    if (end < 0) {
        ++s.losts;
        return kProcessors;
    }
    if (what == kPacked) {
        ++s.packed;
        return kCopied;
    }
    if ((s.pictures < kSeen || s.pictures % kEvery == 0) && !io.right()) {
        s.off = true;
        return kProcessors;
    }
    ++s.pictures;
    return kCopied;
}

}  // namespace baldur_dp_copy
