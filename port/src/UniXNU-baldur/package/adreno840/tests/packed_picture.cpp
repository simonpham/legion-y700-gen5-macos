// SPDX-License-Identifier: MIT
// PackedPicture.h against the driver's own layout function (Mesa's fdl6 layout) and against what macOS allocates.
//   xcrun clang++ -std=c++20 -O2 -Wall -Wextra package/adreno840/tests/packed_picture.cpp -o /tmp/packed && /tmp/packed
#include <cstdio>
#include <cstdlib>
#include <initializer_list>
#include "../PackedPicture.h"
#define CHECK(ok) do { if (!(ok)) { printf("FAILED line %d: %s\n", __LINE__, #ok); exit(1); } } while (0)

// Printed by tests/reference.cpp ("reference layout"): width, height, row of tiles, where the pixels begin, row of flags, the register for it, all.
static const struct {uint32_t w, h, stride; uint64_t pixels; uint32_t flagStride, flagPitch; uint64_t bytes;} kLayouts[] = {
    {3040, 1904, 12288, 94208, 192, 0x5c003, 23490560},
    {1904, 3040, 7680, 98304, 128, 0x60002, 23445504},
    {3840, 2160, 15360, 139264, 256, 0x88004, 33316864},
    {5120, 2880, 20480, 233472, 320, 0xe4005, 59215872},
    {2560, 1440, 10240, 73728, 192, 0x48003, 14819328},
    {1920, 1080, 7680, 36864, 128, 0x24002, 8392704},
    {3024, 1964, 12288, 98304, 192, 0x60003, 24281088},
    {1366, 768, 5632, 24576, 128, 0x18002, 4349952},
    {1000, 777, 4096, 16384, 64, 0x10001, 3227648},
    {640, 480, 2560, 8192, 64, 0x8001, 1236992},
    {257, 65, 1280, 4096, 64, 0x4001, 106496},
    {64, 16, 256, 4096, 64, 0x4001, 8192},
    {17, 5, 256, 4096, 64, 0x4001, 8192},
    {16, 1, 256, 4096, 64, 0x4001, 8192},
};
// What macOS 27.3 gave '&BGA' surfaces of these sizes on the tablet (IOSurfaceGetAllocSize). 1920x1080 is the one it makes too small for flags and tiles.
static const struct {uint32_t w, h; uint64_t allocation; bool compressed;} kSurfaces[] = {
    {3040, 1904, 23658496, true},
    {3840, 2160, 33554432, true},
    {5120, 2880, 59244544, true},
    {2560, 1440, 15138816, true},
    {1920, 1080, 8388608, false},
    {640, 480, 1314816, true},
};

int main()
{
    using namespace baldur_packed;
    Picture p;
    for (const auto &l : kLayouts) {
        const uint64_t enough = up(l.bytes, kPage) + 1;                              // more than the last whole page it needs
        CHECK(find(kBgra, l.w, l.h, enough, p) && p.compressed && p.bytesPerPixel == 4);
        CHECK(p.stride == l.stride && p.pixels == l.pixels && p.flagStride == l.flagStride && p.flagPitch == l.flagPitch && p.bytes == l.bytes);
        // One byte less: plain rows from the first byte on, whose length every engine takes, or nothing.
        const uint64_t row = (uint64_t(l.w) * 4 + 255) / 256 * 256;
        CHECK(find(kBgra, l.w, l.h, enough - 1, p) == (row * l.h <= enough - 1) && !p.compressed && p.stride == row && !p.pixels && !p.flagPitch && p.bytes == row * l.h);
        CHECK(!find(kBgra, l.w, l.h, row * l.h - 1, p));
        // The driver knows the exact size, the kernel one rounded up to pages of either size: they must find the same.
        for (uint64_t size = l.bytes > 40000 ? l.bytes - 40000 : 1; size < l.bytes + 40000; size += 511) {
            Picture rounded;
            for (const uint64_t page : {uint64_t(4096), kPage}) {
                if (!find(kBgra, l.w, l.h, size, p)) continue;
                CHECK(p.bytes <= size && find(kBgra, l.w, l.h, up(size, page), rounded) && rounded.compressed == p.compressed && rounded.stride == p.stride);
            }
        }
        // Half floats: always rows, whatever there is room for.
        const uint64_t wide = (uint64_t(l.w) * 8 + 255) / 256 * 256;
        CHECK(find(kHalf, l.w, l.h, 1ull << 32, p) && !p.compressed && p.bytesPerPixel == 8 && p.stride == wide && p.bytes == wide * l.h && !p.pixels);
        CHECK(!find(kHalf, l.w, l.h, wide * l.h - 1, p));
    }
    for (const auto &s : kSurfaces) CHECK(find(kBgra, s.w, s.h, s.allocation, p) && p.compressed == s.compressed && p.bytes <= s.allocation);
    CHECK(find(kBgra, 15, 100, 1 << 20, p) && !p.compressed);                    // too narrow for tiles
    for (const uint32_t other : {0x42475241u, 0x52476841u, 0x266c3172u, 0u}) CHECK(!find(other, 640, 480, 1 << 24, p) && !bytesPerPixel(other));
    CHECK(!find(kBgra, 0, 480, 1 << 24, p) && !find(kBgra, 640, 0, 1 << 24, p) && !find(kBgra, 16385, 4, 1 << 24, p) && !find(kBgra, 4, 16385, 1 << 24, p));
    puts("ok");
}
