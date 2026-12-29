// SPDX-License-Identifier: BSD-2-Clause-Patent
// The core's shared budget: sessions are admitted by their summed frames, as in Linux iris (iris_utils.c:110-145, iris_vidc.c:62-77), and the clock is the
// lowest operating point covering every session's cycles (iris_power.c:78-119, iris_vpu_common.c:466-506, devfreq_recommended_opp in iris_resources.c:80-89).
// BALDUR: the rate is judged as in Qualcomm's own driver for this chip (msm_vidc_check_core_mbps): it refuses an encoder that is too much for the core beside the
// other encoders, and never a decoder. iris refuses those too, by the pictures handed over in the last second. A player that fills its buffer hands over several times
// what it shows: while one film did that, the next was refused and decoded by the processor, Chrome's second 4K film at three cores (log 45).
#pragma once
#include <stdint.h>
#include "VideoHw.h"

namespace sm8750video { namespace vload {
// iris_platform_vpu3x.c:225-227 (sm8750_data): 16 sessions, two 8K frames (NUM_MBS_8K, iris_platform_common.h:26) and 8K60.
constexpr unsigned kMaxSessions = 16;
constexpr uint32_t kMaxCoreMbpf = (8192u * 4352u / 256u) * 2u;
constexpr uint32_t kMaxCoreMbps = (7680u * 4320u / 256u) * 60u;
// iris_platform_common.h:24-25.
constexpr uint32_t kDefaultFps = 30, kMaximumFps = 480;
// iris_platform_sm8550.h:23-25 (sm8750_data.inst_caps); PIPE = num_vpp_pipe (iris_ctrls.c:482-488, iris_platform_vpu3x.c:222).
constexpr uint64_t kMbCyclesVpp = 200, kMbCyclesFw = 489583, kMbCyclesFwVpp = 66234, kPipes = 4;
constexpr uint64_t kOneSecondUs = 1000000;

inline uint32_t mbpf(uint32_t width, uint32_t height) { return ((width + 15u) / 16u) * ((height + 15u) / 16u); }

// One session's demand. fps is iris's frame_rate: a decoder starts at MAXIMUM_FPS (iris_vdec.c:58), an encoder at its configured
// rate (iris_venc.c:69-70, 435-437); a decoder then measures queued inputs per second, clamped (iris_vdec.c:458-468).
struct Demand {
  uint32_t kind = 0;          // sessions of one kind share kindLimit (the capability table's concurrent instances)
  unsigned kindLimit = kMaxSessions;
  uint32_t mbpf = 0, fps = 0, stage = 2;
  uint32_t maxInput = 0;      // the largest input queued: iris_scale_clocks' data_size
  uint32_t pipes = kPipes;    // BALDUR: 2 on SM8850
  bool decoder = false;
  uint32_t counted = 0;
  uint64_t windowUs = 0;
  void queued(uint64_t nowUs, uint32_t bytes)
  {
    if (bytes > maxInput) maxInput = bytes;
    if (!decoder) return;
    if (!counted) windowUs = nowUs;
    ++counted;
    if (nowUs - windowUs < kOneSecondUs) return;
    fps = counted < kDefaultFps ? kDefaultFps : counted > kMaximumFps ? kMaximumFps : counted;
    counted = 0;
  }
  uint64_t encoderMbps() const { return decoder ? 0 : uint64_t(mbpf) * fps; }
  // iris_vpu3x_vpu4x_calculate_frequency, in Hz.
  uint64_t cycles() const
  {
    const uint64_t rate = fps, mbps = uint64_t(mbpf) * rate;
    uint64_t vpp = mbps * kMbCyclesVpp / pipes;
    const uint64_t fwVpp = rate * kMbCyclesFwVpp;
    vpp += vpp / 20 > fwVpp ? vpp / 20 : fwVpp;
    vpp += vpp * 59 / 1000;
    if (stage == 2) vpp += vpp * 5 / 100;
    uint64_t vsp = rate * maxInput * 8 / 2;
    vsp = vsp * 21 / 20;
    if (stage == 1) vsp *= 3;
    const uint64_t fw = rate * kMbCyclesFw;
    const uint64_t most = vpp > vsp ? vpp : vsp;
    return most > fw ? most : fw;
  }
};

enum class Admit { Ok, Sessions, Kind, Mbpf, Mbps };
inline const char *admitName(Admit a)
{
  switch (a) {
  case Admit::Sessions: return "too many sessions";
  case Admit::Kind: return "too many of this codec";
  case Admit::Mbpf: return "too many pixels in all frames";
  case Admit::Mbps: return "too many pixels a second for the encoders";
  default: return "no free entry";
  }
}
struct Budget {
  const Demand *sessions[kMaxSessions] = {};
  unsigned count = 0;
  Admit admit(const Demand &d) const
  {
    if (count >= kMaxSessions) return Admit::Sessions;
    unsigned sameKind = 0;
    uint64_t frames = d.mbpf, rate = d.encoderMbps();
    for (unsigned i = 0; i < count; ++i) {
      frames += sessions[i]->mbpf;
      rate += sessions[i]->encoderMbps();
      if (sessions[i]->kind == d.kind) ++sameKind;
    }
    if (sameKind >= d.kindLimit) return Admit::Kind;
    if (frames > kMaxCoreMbpf) return Admit::Mbpf;
    if (!d.decoder && rate > kMaxCoreMbps) return Admit::Mbps;
    return Admit::Ok;
  }
  bool add(const Demand *d)
  {
    if (count >= kMaxSessions) return false;
    sessions[count++] = d;
    return true;
  }
  void remove(const Demand *d)
  {
    for (unsigned i = 0; i < count; ++i)
      if (sessions[i] == d) {
        sessions[i] = sessions[--count];
        sessions[count] = nullptr;
        return;
      }
  }
  uint64_t cycles() const
  {
    uint64_t sum = 0;
    for (unsigned i = 0; i < count; ++i) sum += sessions[i]->cycles();
    return sum;
  }
};

// The open sessions (iris core->instances), each with an ID that none of the last 65,000 had.
struct Sessions {
  enum Phase : uint8_t { Idle, Reserved, Running, Closing, Poisoned };
  struct Entry {
    uint32_t id = 0;
    Phase phase = Idle;
  };
  Entry entries[kMaxSessions];
  uint32_t serial = 0;
  int acquire(uint32_t *s)
  {
    if (!s) return -22;
    for (auto &e : entries)
      if (e.phase == Idle) {
        do serial = serial % 0xffff + 1;                // never 0, and round again
        while (inUse(0x56360000u | serial));
        e.id = 0x56360000u | serial;
        e.phase = Reserved;
        *s = e.id;
        return 0;
      }
    return -16;
  }
  bool inUse(uint32_t s) const
  {
    for (const auto &e : entries)
      if (e.phase != Idle && e.id == s) return true;
    return false;
  }
  int index(uint32_t s) const
  {
    for (unsigned i = 0; s && i < kMaxSessions; ++i)
      if (entries[i].id == s && (entries[i].phase == Reserved || entries[i].phase == Running)) return int(i);
    return -1;
  }
  bool start(uint32_t s)
  {
    const int i = index(s);
    if (i < 0 || entries[i].phase != Reserved) return false;
    entries[i].phase = Running;
    return true;
  }
  int closing(uint32_t s, bool loans)
  {
    const int i = index(s);
    if (i < 0) return -22;
    if (loans) return -16;
    entries[i].phase = Closing;
    return 0;
  }
  // A session whose memory or firmware state could not be released keeps its entry: nothing reuses what it may still own.
  void closed(uint32_t s, bool poisoned)
  {
    for (auto &e : entries)
      if (s && e.id == s && e.phase == Closing) {
        e.phase = poisoned ? Poisoned : Idle;
        if (!poisoned) e.id = 0;
        return;
      }
  }
};

// The operating point's rate from its PLL0 L and 16-bit alpha over XO, through the mvs0 divider.
constexpr uint64_t oppHz(const VideoOpp &o) { return (kXoHz * o.pllL + ((kXoHz * o.pllAlpha) >> 16)) / (kMvs0DivFor240 + 1); }
// The lowest operating point at or above the rate, else the highest; the lowest without a session.
inline unsigned oppFor(uint64_t hz, SocProfile soc = SocProfile::Sm8750)
{
  if (soc == SocProfile::Sm8850) {   // BALDUR: its own table (the mvs0 clock)
    for (unsigned i = 0; i < sm8850::kVideoOppCount; ++i)
      if (uint64_t(sm8850::kVideoOpps[i].coreMHz) * 1000000 >= hz) return i;
    return sm8850::kVideoOppCount - 1u;
  }
  for (unsigned i = 0; i < kVideoOppCount; ++i)
    if (oppHz(kVideoOpps[i]) >= hz) return i;
  return kVideoOppCount - 1u;
}
} }
