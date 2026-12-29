// SPDX-License-Identifier: MIT
// How the pixels of a picture lie in the surface macOS made for it. Core Animation asks for compressed surfaces for its screens and windows ('&BGA' and
// '&RhA' instead of 'BGRA' and 'RGhA'); macOS gives them the size of Apple's own compressed format and names a row length of that format, neither of
// which means anything to an Adreno. Everyone who touches the memory must agree on what is there instead: the Metal driver that draws it and the
// kernel's displays that show it. This header is that agreement, and both sides compile this very file.
//
// '&BGA': the Adreno's own compressed form (UBWC: one byte for every block of 16 x 4 pixels, then the pixels in tiles) if it fits into what macOS
// allocated, plain rows otherwise. '&RhA': always plain rows, because the displays' own pictures of that kind are converted by the processors, which
// cannot read the tiles. One of the forms always fits: checked against macOS 27.3's allocation for 1500 sizes in both formats on the tablet.
// The driver knows the size macOS asked for, the kernel the size in whole pages of 16 KiB: what fits must be the same for both, so only the pages
// that are filled in either case count.
// The numbers are those of nm_a740_compute_ubwc4_layout (Mesa's fdl6 layout) for one sample, one level, one layer; tests/packed_picture.cpp has them.
#pragma once
#include <stdint.h>

namespace baldur_packed {

constexpr uint32_t kBgra = 0x26424741, kHalf = 0x26526841;              // '&BGA', '&RhA'
constexpr uint64_t kPage = 16384;

struct Picture {
    bool compressed;            // false: plain rows
    uint32_t bytesPerPixel;
    uint32_t stride;            // of a row of pixels, or of tiles
    uint64_t pixels;            // where they begin in the surface; the flag bytes, if any, are at its first byte
    uint32_t flagStride;
    uint32_t flagPitch;         // what the chip's *_FLAG_BUFFER_PITCH registers want
    uint64_t bytes;             // all of it, from the surface's first byte
};

constexpr uint32_t bytesPerPixel(uint32_t format) { return format == kBgra ? 4 : format == kHalf ? 8 : 0; }
constexpr uint64_t up(uint64_t value, uint64_t to) { return (value + to - 1) / to * to; }

// False for a surface of another kind, or one in which no form fits.
inline bool find(uint32_t format, uint32_t width, uint32_t height, uint64_t allocation, Picture &p)
{
    p = Picture{};
    const uint32_t bytes = bytesPerPixel(format);
    if (!bytes || !width || !height || width > 16384 || height > 16384) return false;
    p.bytesPerPixel = bytes;
    if (format == kBgra && width >= 16) {
        const uint64_t stride = up(width, 64) * 4, pixels = up(stride * up(height, 16), 4096);
        const uint64_t across = up(up(width, 16) / 16, 64), down = up(up(height, 4) / 4, 16), flags = up(across * down, 4096);
        if (allocation && flags + pixels <= (allocation - 1) / kPage * kPage) {
            p.compressed = true;
            p.stride = uint32_t(stride);
            p.pixels = flags;
            p.flagStride = uint32_t(across);
            p.flagPitch = uint32_t(across >> 6) | uint32_t(flags >> 2 >> 7) << 11;
            p.bytes = flags + pixels;
            return true;
        }
    }
    p.stride = uint32_t(up(uint64_t(width) * bytes, 256));
    p.bytes = uint64_t(p.stride) * height;
    return p.bytes <= allocation;
}

}
