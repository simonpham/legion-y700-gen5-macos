// SPDX-License-Identifier: MIT
// The command buffer with which the Adreno 840's 2D engine turns the picture by a quarter onto the panel's buffer, copies it as it is into the monitor's,
// or brings a part of one picture into a part of another at another size (a mirrored display, BaldurMirror.inc): one CP_BLIT. No IOKit, no hardware:
// tests/gpu_turn_packets.cpp compares it word by word with what NativeMetal's writer and Mesa's register headers make.
//
// Registers and their meaning: Mesa's a6xx.xml (MIT); the order of the packets: Turnip's r2d_* functions (tu_clear_blit.cc, MIT), which use this
// engine for VK_QCOM_rotated_copy_commands on every generation. Picture and panel have the same format and byte order here (8_8_8_8, no swap), so
// that every byte arrives as it is. A compressed picture (PackedPicture.h) is unpacked on the way; its tiles hold red first, as the chip likes it, and
// the panel's rows blue first like every plain picture of macOS's: that is the destination's swap WXYZ. The black of a fill and the words for ten bits,
// half floats and a smooth copy are those of Turnip's r2d_clear_value, r2d_setup_common and r2d_src.
#pragma once
#include <stdint.h>
#include "GpuTurnPreamble.h"

namespace baldur_gputurn {

struct Blit {
    uint64_t picture;           // GPU addresses, multiples of 64
    uint64_t panel;
    uint32_t pictureStride;     // bytes, multiples of 64
    uint32_t panelStride;
    uint32_t width, height;     // of the picture; the panel is height wide and width high, the monitor (turn 0) as the picture
    uint32_t turn;              // 90 or 270, as in PanelTurn.h; 0: not turned
    uint64_t times;             // where the GPU's clock is written: two 64-bit values, before and after
    uint64_t flags = 0;         // of a compressed picture: where its flag bytes are. picture and pictureStride are those of its tiles then
    uint32_t flagPitch = 0;     // PackedPicture.h's
};

constexpr uint32_t kMost = 16384;                                       // pixels either way: what the engine's fields hold
constexpr uint32_t kWords = sizeof kPreamble / 4 + 80;                  // more than build() needs

// One of a copy's two pictures. Ten: two bits of alpha and ten for each colour; half: half floats.
enum class Kind : uint8_t {eight, ten, half};
struct Side {
    uint64_t pixels;            // GPU address, a multiple of 64
    uint32_t stride;            // bytes, a multiple of 64
    uint32_t width, height;
    Kind kind;
    bool blueFirst;             // the order of plain rows of macOS's, except half floats; the tiles of a compressed picture hold red first
    uint64_t flags = 0;         // as in Blit
    uint32_t flagPitch = 0;
};
struct Box {uint32_t x, y, width, height;};
struct Copy {
    Side from, to;
    Box source, target;         // in whole pixels. Of two sizes: the picture is made larger or smaller
    bool smooth;                // mixes neighbouring pixels when the sizes differ
    bool fill;                  // the target gets black that covers, and from is not looked at
    uint32_t turn;              // as in Blit
    uint64_t times;
};

inline bool usable(const Side &s)
{
    return s.pixels && !((s.pixels | s.stride) & 63) && s.width > 1 && s.height > 1 && s.width <= kMost && s.height <= kMost &&
           s.stride >= s.width * (s.kind == Kind::half ? 8 : 4) && s.stride < (1u << 20) &&
           (!s.flags || (s.kind == Kind::eight && !s.blueFirst && !((s.flags | s.pixels) & 4095) && s.width >= 16 && !(s.stride & 255) && s.flagPitch));
}
inline bool inside(const Box &b, const Side &s)
{
    return b.width && b.height && b.x < s.width && b.y < s.height && b.width <= s.width - b.x && b.height <= s.height - b.y;
}
inline bool usable(const Copy &c)
{
    return c.times && !(c.times & 7) && usable(c.to) && inside(c.target, c.to) && (c.fill || (usable(c.from) && inside(c.source, c.from))) &&
           (!c.turn || (!c.fill && (c.turn == 90 || c.turn == 270)));
}

// Picture and panel have the same order, whatever it is called; only a compressed one and plain rows differ.
inline Copy whole(const Blit &b)
{
    const uint32_t across = b.turn ? b.height : b.width, down = b.turn ? b.width : b.height;
    return {{b.picture, b.pictureStride, b.width, b.height, Kind::eight, false, b.flags, b.flagPitch},
            {b.panel, b.panelStride, across, down, Kind::eight, b.flags != 0}, {0, 0, b.width, b.height}, {0, 0, across, down}, false, false, b.turn, b.times};
}
inline bool usable(const Blit &b) { return usable(whole(b)); }

// The ways a 2D copy can go; the numbers of enum a6xx_rotation. Clockwise by 90: picture (x, y) -> (height - 1 - y, x), which is PanelTurn's 270.
enum : uint32_t {kAsItIs = 0, kClockwise = 1, kCounterClockwise = 3};
inline uint32_t rotation(uint32_t turn) { return !turn ? kAsItIs : turn == 270 ? kClockwise : kCounterClockwise; }

namespace detail {
constexpr uint32_t odd(uint32_t v) { return (0x9669u >> (0xf & (v ^ v >> 4 ^ v >> 8 ^ v >> 12 ^ v >> 16 ^ v >> 20 ^ v >> 24 ^ v >> 28))) & 1; }
constexpr uint32_t type4(uint32_t reg, uint32_t count) { return 4u << 28 | count | odd(count) << 7 | (reg & 0x3ffff) << 8 | odd(reg) << 27; }
constexpr uint32_t type7(uint32_t op, uint32_t count) { return 7u << 28 | count | odd(count) << 15 | (op & 0x7f) << 16 | odd(op) << 23; }
enum : uint32_t {
    kWaitForIdle = 0x26, kWaitMemWrites = 0x12, kSetDrawState = 0x43, kSetMarker = 0x65, kEventWrite = 0x46, kBlit = 0x2c, kRegToMem = 0x3e,
    kColourClean = 0x21, kDepthClean = 0x20, kCacheClean = 0x31, kResolveClean = 0x1a,
    kEight = 0x30, kTen = 0x36, kTenWritten = 0x37, kHalf = 0x62,      // FMT6_8_8_8_8_UNORM, 10_10_10_2_UNORM, 10_10_10_2_UNORM_DEST, 16_16_16_16_FLOAT
    kSmooth = 1u << 16, kSolid = 1u << 7, kHalves = 3u << 24,           // FILTER, SOLID_COLOR, R2D_FLOAT16
    kCompressed = 3u << 8 | 1u << 12,                                   // TILE6_3, with flags
    kBlueFirst = 1u << 10,                                              // WXYZ
    kClock = 0x08e7,                                                    // CP_ALWAYS_ON_COUNTER, 19.2 MHz
};
}  // namespace detail

// Writes the commands. out: room for kWords. Returns how many there are; 0: it cannot be done.
inline uint32_t build(const Copy &c, uint32_t *out)
{
    using namespace detail;
    if (!usable(c)) return 0;
    uint32_t n = 0;
    auto word = [&](uint32_t v) { out[n++] = v; };
    auto address = [&](uint64_t v) { word(uint32_t(v)), word(uint32_t(v >> 32)); };
    auto set = [&](uint32_t reg, uint32_t v) { word(type4(reg, 1)), word(v); };
    auto event = [&](uint32_t v) { word(type7(kEventWrite, 1)), word(v); };
    auto time = [&](uint64_t at) { word(type7(kRegToMem, 3)), word(kClock | 2u << 18 | 1u << 30), address(at); };
    auto format = [](const Side &s, uint32_t ten) { return s.kind == Kind::eight ? uint32_t(kEight) : s.kind == Kind::ten ? ten : uint32_t(kHalf); };
    auto layout = [](const Side &s) { return (s.flags ? kCompressed : 0) | (s.blueFirst ? kBlueFirst : 0); };

    for (uint32_t v : kPreamble) word(v);
    word(type7(kWaitForIdle, 0));
    time(c.times);
    word(type7(kSetDrawState, 3)), word(1u << 18), address(0);          // no draw state groups
    word(type7(kSetMarker, 1)), word(0xc);                              // RM6_BLIT2DSCALE
    // Eight bits go through the engine as they are (R2D_UNORM8), everything else as half floats.
    const bool eight = c.to.kind == Kind::eight;
    const uint32_t written = format(c.to, kTenWritten);
    const uint32_t control = rotation(c.turn) | written << 8 | 0xfu << 20 | (eight ? 0 : kHalves) | (c.fill ? kSolid : 0);     // all four channels, TYPE_TILED
    set(0x8c01, 0);                                                     // RB_A2D_PIXEL_CNTL
    set(0x8c00, control);                                               // RB_A2D_BLT_CNTL
    set(0x8500, control);                                               // GRAS_A2D_BLT_CNTL
    set(0xb2d2, 1u << 29);                                              // TPL1_A2D_BLT_CNTL: a 2D texture
    set(0xa9bf, (eight ? kEight : kHalf) << 3 | 0xfu << 12);            // SP_A2D_OUTPUT_INFO
    if (!c.fill) {
        word(type4(0xb2c0, 5));                                         // TPL1_A2D_SRC_TEXTURE_INFO, SIZE, BASE, PITCH
        word(format(c.from, kTen) | layout(c.from) | (c.smooth ? kSmooth : 0) | 1u << 20 | 1u << 22);
        word(c.from.width | c.from.height << 15), address(c.from.pixels), word(c.from.stride << 3);
        word(type4(0xb2ca, 3)), address(c.from.flags), word(c.from.flags ? c.from.flagPitch : 0);     // TPL1_A2D_SRC_TEXTURE_FLAG_BASE, PITCH
    }
    word(type4(0x8c17, 4));                                             // RB_A2D_DEST_BUFFER_INFO, BASE, PITCH
    word(written | layout(c.to)), address(c.to.pixels), word(c.to.stride >> 6);
    word(type4(0x8c20, 3)), address(c.to.flags), word(c.to.flags ? c.to.flagPitch : 0);     // RB_A2D_DEST_FLAG_BUFFER_BASE, PITCH
    if (c.fill) word(type4(0x8c2c, 4)), address(0), word(0), word(eight ? 0xff : 0x3c00);   // RB_A2D_CLEAR_COLOR_DW0..3: alpha is one
    const Box &to = c.target, &from = c.source;
    const uint32_t first = to.x | to.y << 16, last = (to.x + to.width - 1) | (to.y + to.height - 1) << 16;
    word(type4(0x8505, 2)), word(first), word(last);                    // GRAS_A2D_DEST_TL, BR
    if (!c.fill) {
        word(type4(0x8501, 4));                                         // GRAS_A2D_SRC_XMIN, XMAX, YMIN, YMAX
        word(from.x << 8), word((from.x + from.width - 1) << 8), word(from.y << 8), word((from.y + from.height - 1) << 8);
    }
    word(type4(0x8507, 2)), word(first), word(last);                    // GRAS_A2D_SCISSOR_TL, BR
    word(type7(kBlit, 1)), word(3);                                     // BLIT_OP_SCALE
    // Everything the engine has written goes to memory; the ring's own end of a submission cleans again and writes the fence.
    event(kColourClean), event(kDepthClean), event(kCacheClean), event(kResolveClean);
    word(type7(kWaitMemWrites, 0)), word(type7(kWaitForIdle, 0));
    time(c.times + 8);
    word(type7(kWaitMemWrites, 0));
    return n;
}
inline uint32_t build(const Blit &b, uint32_t *out) { return build(whole(b), out); }

}  // namespace baldur_gputurn
