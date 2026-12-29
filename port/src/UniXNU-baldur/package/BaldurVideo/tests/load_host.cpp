// SPDX-License-Identifier: BSD-2-Clause-Patent
// The core shared by its sessions: admission by summed macroblock load, the per-codec session limits of the capability table,
// the clock that covers every session, and the IOVA ranges each session's arena and zero-copy window take.
#include <cstdio>
#include <cstdint>
#include "VideoLoad.h"
#include "VideoBringup.h"
using namespace sm8750video;
static unsigned failures = 0;
#define CHECK(x) do { if (!(x)) { std::printf("FAIL line %u: %s\n", __LINE__, #x); ++failures; } } while (0)

static vload::Demand decoder(uint32_t w, uint32_t h, uint32_t kind = 0x61766331u, unsigned limit = 16)
{
  vload::Demand d;
  d.kind = kind;
  d.kindLimit = limit;
  d.mbpf = vload::mbpf(w, h);
  d.fps = vload::kMaximumFps;
  d.decoder = true;
  return d;
}

static void admissionTests()
{
  // Two 8K frames fill the frame budget exactly (two encoders at 24 fps stay within 8K60); a third frame does not fit.
  vload::Budget b;
  vload::Demand k8a, k8b, small;
  k8a.mbpf = k8b.mbpf = vload::mbpf(8192, 4352);
  small.mbpf = vload::mbpf(320, 240);
  k8a.fps = k8b.fps = small.fps = 24;
  CHECK(b.admit(k8a) == vload::Admit::Ok && b.add(&k8a));
  CHECK(b.admit(k8b) == vload::Admit::Ok && b.add(&k8b));
  CHECK(b.admit(small) == vload::Admit::Mbpf);
  b.remove(&k8b);
  CHECK(b.count == 1 && b.admit(small) == vload::Admit::Ok);
  b.remove(&k8a);
  // Two 8K films and a small one: their frames fit.
  vload::Demand d8a = decoder(7680, 4320), d8b = decoder(7680, 4320), d8c = decoder(320, 240);
  CHECK(b.add(&d8a) && b.admit(d8b) == vload::Admit::Ok && b.add(&d8b) && b.admit(d8c) == vload::Admit::Ok);
  b.remove(&d8a);
  b.remove(&d8b);

  // As Chrome does it: a 4K60 film plays, a second one starts at 1080p, fills its buffer as fast as the core decodes, and goes on in 4K. No film is
  // refused for what another is handed ahead, only the clock follows.
  vload::Demand first = decoder(3840, 2160), start = decoder(1920, 1080), second = decoder(3840, 2160);
  uint64_t now = 1000000;
  for (unsigned i = 0; i < 150; ++i, now += 8000) first.queued(now, 1000);
  for (unsigned i = 0; i < 480; ++i, now += 2200) start.queued(now, 1000);
  CHECK(first.fps == 126 && start.fps == 456 && b.add(&first) && b.add(&start));
  const uint64_t before = b.cycles();
  CHECK(b.admit(second) == vload::Admit::Ok && b.add(&second) && b.cycles() > before);
  // An encoder beside them has the core's rate to itself and the other encoders: 8K60.
  vload::Demand live, screen;
  live.mbpf = vload::mbpf(3840, 2160);
  live.fps = 120;
  screen.mbpf = live.mbpf;
  screen.fps = 121;
  CHECK(b.admit(live) == vload::Admit::Ok && b.add(&live) && b.admit(screen) == vload::Admit::Mbps);
  screen.fps = 120;
  CHECK(b.admit(screen) == vload::Admit::Ok);
  b.remove(&first);
  b.remove(&start);
  b.remove(&second);
  b.remove(&live);

  // Sixteen sessions at most; VP9 six of them.
  vload::Demand many[17];
  for (auto &d : many) d = decoder(640, 480);
  for (unsigned i = 0; i < vload::kMaxSessions; ++i) CHECK(b.admit(many[i]) == vload::Admit::Ok && b.add(&many[i]));
  CHECK(b.admit(many[16]) == vload::Admit::Sessions && !b.add(&many[16]));
  for (auto &d : many) b.remove(&d);
  CHECK(b.count == 0);
  const auto *vp9 = caps::findById(caps::CodecId::Vp9);
  vload::Demand v[7];
  for (auto &d : v) d = decoder(1920, 1088, vp9->fourcc, vp9->maxSessions);
  for (unsigned i = 0; i < 6; ++i) CHECK(b.admit(v[i]) == vload::Admit::Ok && b.add(&v[i]));
  CHECK(b.admit(v[6]) == vload::Admit::Kind);
  vload::Demand avc = decoder(1920, 1088);
  CHECK(b.admit(avc) == vload::Admit::Ok);
}

static void rateTests()
{
  // iris_vdec.c:458-468: inputs counted over each second from its first, clamped to [30, 480].
  vload::Demand d = decoder(1920, 1088);
  uint64_t now = 1000000;
  for (unsigned i = 0; i < 60; ++i, now += 16000) d.queued(now, 1000);
  CHECK(d.fps == vload::kMaximumFps);
  d.queued(now + 100000, 2000);
  CHECK(d.fps == 61 && d.maxInput == 2000 && d.counted == 0);
  for (unsigned i = 0; i < 3; ++i, now += 500000) d.queued(now + 2000000, 10);
  CHECK(d.fps == vload::kDefaultFps);
}

static void clockTests()
{
  // The seven DT operating points, lowest first; the rate picks the lowest at or above it, else the highest.
  CHECK(kVideoOppCount == 7 && vload::oppHz(kVideoOpps[0]) == 240000000u && vload::oppHz(kVideoOpps[6]) == 630000000u);
  CHECK(vload::oppFor(0) == 0 && vload::oppFor(240000000u) == 0 && vload::oppFor(240000001u) == 1);
  CHECK(vload::oppHz(kVideoOpps[4]) == 533333398u && vload::oppFor(533333398u) == 4 && vload::oppFor(533333399u) == 5);
  CHECK(vload::oppFor(631000000u) == 6);
  // iris_vpu3x_vpu4x_calculate_frequency, worked by hand: 1080p30 is 8160 MBs x 30 x 200 / 4 = 12.24 M VPP cycles, plus the
  // firmware's 30 x 66234 (more than a twentieth), 5.9% for four pipes and 5% for stage 2: 15819734 Hz, above its 30 x 489583.
  vload::Demand hd = decoder(1920, 1080);
  hd.fps = 30;
  CHECK(hd.cycles() == 15819734u);
  // 4K60: 32400 MBs x 60 x 200 / 4, a twentieth more, then the same two factors.
  vload::Demand uhd = decoder(3840, 2160);
  uhd.fps = 60;
  CHECK(uhd.cycles() == 113485617u && vload::oppFor(uhd.cycles()) == 0);
  // The clock follows the sum: four 4K60 streams need 454 MHz (the 533 MHz point), eight the top one.
  vload::Budget b;
  vload::Demand s[8];
  for (auto &d : s) d = uhd;
  for (unsigned i = 0; i < 4; ++i) b.add(&s[i]);
  CHECK(b.cycles() == 453942468u && vload::oppFor(b.cycles()) == 4);
  for (unsigned i = 4; i < 8; ++i) b.add(&s[i]);
  CHECK(vload::oppFor(b.cycles()) == 6);
  // A decoder starts at 480 fps until its first second is measured: 1080p asks for 253 MHz.
  vload::Budget fresh;
  vload::Demand starting = decoder(1920, 1080);
  fresh.add(&starting);
  CHECK(fresh.cycles() == 253115757u && vload::oppFor(fresh.cycles()) == 1);
  // An encoder's raw input drives its VSP cycles: 1080p NV12 at 30 fps.
  vload::Demand enc;
  enc.mbpf = vload::mbpf(1920, 1080);
  enc.fps = 30;
  enc.maxInput = 1920 * 1088 * 3 / 2;
  CHECK(enc.cycles() == 394813440u && vload::oppFor(enc.cycles()) == 2);
}

static void iovaTests()
{
  // First fit in 2 MiB granules; a freed range is reused; a request larger than what is left is refused.
  IovaSpace<session::kArenaBase, uint32_t(kIovaLimit)> s;
  const uint32_t a = s.take(100u << 20), b = s.take(1u);
  CHECK(a == session::kArenaBase && b == session::kArenaBase + (100u << 20));
  CHECK(s.take(uint32_t(kIovaLimit) - session::kArenaBase) == 0);
  s.give(a, 100u << 20);
  CHECK(s.take(98u << 20) == a && s.take(4u << 20) == b + (2u << 20));
  CHECK(s.take(0) == 0);
}

int main()
{
  admissionTests();
  rateTests();
  clockTests();
  iovaTests();
  std::printf("Sm8750Video load host: %s\n", failures ? "FAIL" : "PASS");
  return failures ? 1 : 0;
}
