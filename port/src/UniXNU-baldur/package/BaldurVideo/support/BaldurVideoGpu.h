// SPDX-License-Identifier: BSD-2-Clause-Patent
// A picture for the encoder may still be drawn: a program sends it when the GPU's work is submitted, not when it is done. The encoder copies the pixels, so
// it has to wait for that work. note() keeps the number of the GPU's latest job when the picture arrives, which is this picture's own or a later one;
// finished() waits until the GPU is past it. Jobs submitted meanwhile don't count, so pictures in a row don't wait for each other.
#pragma once
#include <stdint.h>

// The graphics driver's (NativeAdrenoPublish.cpp). True with both numbers. Else detail[2] says why: 0 no GPU, 1 its lock is taken, 3 it has stopped.
extern "C" bool native_adreno_fences_detail(uint32_t *submitted, uint32_t *retired, uint32_t *detail);

namespace baldurvideo {
struct GpuPicture {
  static constexpr uint64_t kLongestMs = 250;   // a GPU that hangs must not end a recording: the picture is taken as it is then
  uint32_t job = 0;
  bool known = false;

  void note()
  {
    uint32_t done = 0, detail[3] = {};
    known = native_adreno_fences_detail(&job, &done, detail);
  }

  // False: still not done after kLongestMs. nowMs() is a clock, nap() a wait of about a millisecond.
  template <class Now, class Nap> bool finished(Now nowMs, Nap nap)
  {
    const uint64_t end = nowMs() + kLongestMs;
    for (;;) {
      uint32_t latest = 0, done = 0, detail[3] = {};
      if (native_adreno_fences_detail(&latest, &done, detail)) {
        if (!known) { job = latest; known = true; }     // the lock was taken when the picture came
        if (int32_t(done - job) >= 0) return true;
      } else if (detail[2] != 1) {
        return true;                                    // no GPU, or one that writes no more
      }
      if (nowMs() >= end) return false;
      nap();
    }
  }
};
}
