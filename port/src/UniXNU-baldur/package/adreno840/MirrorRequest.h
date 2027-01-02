// SPDX-License-Identifier: MIT
// What the window server asks of Apple's scaling chip, in the words of the GPU's 2D engine. A display that only exists in memory (Screen Mirroring to a
// TV, Sidecar, CGVirtualDisplay) gets its pictures as copies of another display's, made by IOSurfaceAccelerator.framework, and macOS ends the session
// when there is no such chip (BaldurMirror.inc). No IOKit here: tests/mirror_request.cpp has requests recorded from that library on a Mac.
//
// The layout is IOSurfaceAcceleratorTransformSurface's request in macOS 27.2 (recorded) and 27.3.1 (read by the OnePlus Pad 2 Pro port, whose
// Adreno830Mirror.h this follows: MIT, yzddmr6/onepluspad-2pro-macos). Whatever is asked that is not known here is refused, never half done.
#pragma once
#include <stddef.h>
#include <stdint.h>
#include "GpuTurnPackets.h"
#include "PackedPicture.h"

namespace baldur_mirror {

struct Request {
    uint32_t source, destination;                       // IOSurface ids
    uint64_t callback, context, info;                   // whom to tell, and with what
    uint64_t options;
    uint64_t from[4];                                   // x, y, width, height in 16.16 pixels; all zero: the whole picture
    uint32_t width, height;
    uint64_t swap[2];
    uint32_t to[4];                                     // the same in whole pixels
    uint32_t targetWidth, targetHeight;
    struct Event { uint32_t port, unused; uint64_t wait, signal; } events[2];      // the source's and the destination's shared events
    uint8_t unused0[0xcc - 0xa8];
    uint16_t alpha, red, green, blue;                   // of a write-only request
    uint8_t unused1[0x110 - 0xd4];
    struct Colour { uint32_t first, data[4], second, more[4]; } colours[4];        // a conversion, when one of the two words is not zero
};
static_assert(sizeof(Request) == 0x1b0 && offsetof(Request, options) == 0x20 && offsetof(Request, from) == 0x28 && offsetof(Request, width) == 0x48 &&
              offsetof(Request, to) == 0x60 && offsetof(Request, targetWidth) == 0x70 && offsetof(Request, events) == 0x78 &&
              offsetof(Request, alpha) == 0xcc && offsetof(Request, colours) == 0x110, "the library's layout");

constexpr uint64_t kNearest = 1ull << 7;                // NearestFilter
constexpr uint64_t kWriteOnly = 1ull << 49;             // the border around a picture of another shape: one colour, the source is not read
// OptOutBlitClip, the transform's own bit, DitherControl 1, NoCoalesceAsyncIOFenceWrites, DestinationSurfaceDisplayBound: nothing of a pixel changes.
constexpr uint64_t kHarmless = 1ull << 8 | 1ull << 12 | 1ull << 13 | 1ull << 52 | 1ull << 53;

// What IOSurface says of a picture. bytes: of its memory, whole pages.
struct Surface {
    uint32_t format, width, height, planes;
    uint64_t rowBytes, base, bytes;
};

namespace detail {
constexpr uint32_t kBGRA = 0x42475241, kL10R = 0x6c313072, kW30R = 0x77333072, kRGhA = 0x52476841;

// Where the pixels lie, as distances from the surface's first byte; a compressed picture has a flagPitch and its flag bytes at the beginning.
inline const char *side(const Surface &s, baldur_gputurn::Side &out)
{
    using baldur_gputurn::Kind;
    out = {};
    out.width = s.width, out.height = s.height;
    if (s.planes > 1) return "several planes";
    uint64_t needed;
    if (baldur_packed::bytesPerPixel(s.format)) {
        baldur_packed::Picture p;
        if (s.base || !baldur_packed::find(s.format, s.width, s.height, s.bytes, p)) return "a compressed surface's memory";
        out.pixels = p.pixels, out.stride = p.stride, needed = p.bytes;
        out.kind = p.bytesPerPixel == 8 ? Kind::half : Kind::eight;
        out.blueFirst = out.kind == Kind::eight && !p.compressed;
        out.flagPitch = p.compressed ? p.flagPitch : 0;
    } else {
        switch (s.format) {
        case kBGRA: out.kind = Kind::eight, out.blueFirst = true; break;
        case kL10R: case kW30R: out.kind = Kind::ten, out.blueFirst = true; break;
        case kRGhA: out.kind = Kind::half; break;
        default: return "a surface's format";
        }
        if (s.planes || s.rowBytes > UINT32_MAX || s.base > s.bytes) return "a surface's rows";
        out.pixels = s.base, out.stride = uint32_t(s.rowBytes), needed = s.base + s.rowBytes * s.height;
    }
    return needed <= s.bytes ? nullptr : "a surface's memory";
}
}  // namespace detail

// The copy with its real addresses: where the two surfaces' first bytes are for the GPU, and where it writes its clock.
inline baldur_gputurn::Copy placed(baldur_gputurn::Copy c, uint64_t from, uint64_t to, uint64_t times)
{
    c.from.pixels += from, c.from.flags = c.from.flagPitch ? from : 0;
    c.to.pixels += to, c.to.flags = c.to.flagPitch ? to : 0;
    c.times = times;
    return c;
}

// The copy that a request asks for, with distances instead of addresses; or why it is refused. from: null for a write-only request.
inline const char *plan(const Request &q, const Surface *from, const Surface &to, baldur_gputurn::Copy &c)
{
    c = {};
    c.fill = (q.options & kWriteOnly) != 0;
    if (q.options & ~(kNearest | kWriteOnly | kHarmless) || q.swap[0] || q.swap[1]) return "its options";
    for (const auto &colour : q.colours) if (colour.first || colour.second) return "a colour conversion";
    if (c.fill && (q.red | q.green | q.blue)) return "a border that is not black";
    if (to.width != q.targetWidth || to.height != q.targetHeight || (!c.fill && (!from || from->width != q.width || from->height != q.height)))
        return "a surface's size";
    if (const char *const why = detail::side(to, c.to)) return why;
    constexpr uint64_t most = uint64_t(baldur_gputurn::kMost) << 16;
    for (uint64_t v : q.from) if (v > most) return "the part to read";
    auto whole = [](uint64_t v) { return uint32_t((v + 0x8000) >> 16); };       // the engine takes whole pixels
    const uint32_t left = whole(q.from[0]), top = whole(q.from[1]);
    c.source = {left, top, whole(q.from[0] + q.from[2]) - left, whole(q.from[1] + q.from[3]) - top};
    if (!(q.from[0] | q.from[1] | q.from[2] | q.from[3])) c.source = {0, 0, q.width, q.height};
    c.target = {q.to[0], q.to[1], q.to[2], q.to[3]};
    if (!(q.to[0] | q.to[1] | q.to[2] | q.to[3])) c.target = {0, 0, q.targetWidth, q.targetHeight};
    c.smooth = !(q.options & kNearest) && (c.source.width != c.target.width || c.source.height != c.target.height);
    // 'w30r' counts from 384 for black to 894 for white. The engine carries numbers over as they are, so both pictures have that range or neither.
    const bool wide = to.format == detail::kW30R;
    if (c.fill) return wide ? "a border in a wide format" : usable(placed(c, 0, UINT64_C(1) << 32, 64)) ? nullptr : "the part to write";
    if (const char *const why = detail::side(*from, c.from)) return why;
    if ((from->format == detail::kW30R) != wide) return "two ranges of colours";
    if (!inside(c.source, c.from)) return "the part to read";
    if (!inside(c.target, c.to)) return "the part to write";
    return usable(placed(c, UINT64_C(1) << 32, UINT64_C(2) << 32, 64)) ? nullptr : "rows the engine cannot read";
}

}  // namespace baldur_mirror
