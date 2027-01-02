// SPDX-License-Identifier: MIT
// MirrorRequest.h with requests recorded from macOS 27.2's IOSurfaceAccelerator.framework on a Mac (the words that are not zero; the surfaces' ids,
// the callback and its context are replaced), and everything that has to be refused.
//   clang++ -std=c++20 -Wall -Wextra -Wno-multichar -o /tmp/mirror_request tests/mirror_request.cpp && /tmp/mirror_request
#include "../MirrorRequest.h"
#include "../MirrorFixed.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <string>
#include <utility>

#define CHECK(x) do { if (!(x)) { printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #x); exit(1); } } while (0)
using namespace baldur_mirror;
using baldur_gputurn::Copy, baldur_gputurn::Kind;

static Request recorded(std::initializer_list<std::pair<uint32_t, uint32_t>> words)
{
    Request q{};
    for (auto [at, value] : words) memcpy(reinterpret_cast<char *>(&q) + at, &value, 4);
    return q;
}
// A 640 x 400 picture into one of 320 x 240: all of it; a part into a part; the same with NearestFilter, OptOutBlitClip and DitherControl 1.
static const Request kWhole = recorded({{0x00, 0x11}, {0x04, 0x1a}, {0x08, 0x1000}, {0x20, 0x3000}, {0x48, 0x280}, {0x4c, 0x190}, {0x70, 0x140}, {0x74, 0xf0}});
static const Request kPart = recorded({{0x00, 0x11}, {0x04, 0x1a}, {0x08, 0x1000}, {0x20, 0x3000}, {0x28, 0xa8000}, {0x30, 0x140000}, {0x38, 0x12c0000}, {0x40, 0xc80000},
    {0x48, 0x280}, {0x4c, 0x190}, {0x60, 4}, {0x64, 8}, {0x68, 0x64}, {0x6c, 0x32}, {0x70, 0x140}, {0x74, 0xf0}});
static const Request kPlainest = recorded({{0x00, 0x11}, {0x04, 0x1a}, {0x08, 0x1000}, {0x20, 0x3180}, {0x28, 0xa8000}, {0x30, 0x140000}, {0x38, 0x12c0000}, {0x40, 0xc80000},
    {0x48, 0x280}, {0x4c, 0x190}, {0x60, 4}, {0x64, 8}, {0x68, 0x64}, {0x6c, 0x32}, {0x70, 0x140}, {0x74, 0xf0}});

static Surface rows(uint32_t format, uint32_t width, uint32_t height)
{
    const uint64_t row = (uint64_t(width) * (format == 'RGhA' ? 8 : 4) + 63) / 64 * 64;
    return {format, width, height, 0, row, 0, (row * height + 16383) / 16384 * 16384};
}
static bool same(const baldur_gputurn::Box &b, uint32_t x, uint32_t y, uint32_t width, uint32_t height) { return b.x == x && b.y == y && b.width == width && b.height == height; }
static std::string why(const Request &q, const Surface *from, const Surface &to)
{
    Copy c;
    const char *const no = plan(q, from, to, c);
    return no ? no : "";
}

int main()
{
    const Surface from = rows('BGRA', 640, 400), to = rows('BGRA', 320, 240);
    Copy c;
    CHECK(!plan(kWhole, &from, to, c) && same(c.source, 0, 0, 640, 400) && same(c.target, 0, 0, 320, 240) && c.smooth && !c.fill && !c.turn);
    CHECK(c.from.kind == Kind::eight && c.from.blueFirst && c.from.stride == 2560 && !c.from.pixels && !c.from.flagPitch && c.to.blueFirst && c.to.stride == 1280);
    CHECK(!plan(kPart, &from, to, c) && same(c.source, 11, 20, 300, 200) && same(c.target, 4, 8, 100, 50) && c.smooth);        // 10.5 is 11, 310.5 is 311
    CHECK(!plan(kPlainest, &from, to, c) && same(c.source, 11, 20, 300, 200) && !c.smooth);
    const Copy at = placed(c, 0x140000000, 0x150000000, 0x100000040);
    CHECK(at.from.pixels == 0x140000000 && at.to.pixels == 0x150000000 && !at.from.flags && !at.to.flags && at.times == 0x100000040 && baldur_gputurn::usable(at));
    {   // The same size: every pixel as it is. A part that begins within the surface's memory.
        Request q = kWhole;
        q.targetWidth = 640, q.targetHeight = 400;
        Surface there = rows('BGRA', 640, 400);
        there.base = 12288, there.bytes += 16384;
        CHECK(!plan(q, &from, there, c) && !c.smooth && c.to.pixels == 12288);
        there.bytes -= 16384;
        CHECK(why(q, &from, there) == "a surface's memory");
    }
    puts("ok  requests of a Mac's");
    {   // Ten bits, half floats, and how our pictures lie in the surfaces macOS makes for compressed ones.
        Request q = kWhole;
        q.width = 3040, q.height = 1904, q.targetWidth = 1920, q.targetHeight = 1080;
        const Surface half = rows('RGhA', 3040, 1904), ten = rows('l10r', 1920, 1080), hd = rows('BGRA', 1920, 1080);
        CHECK(!plan(q, &half, ten, c) && c.from.kind == Kind::half && !c.from.blueFirst && c.from.stride == 24320 && c.to.kind == Kind::ten && c.to.blueFirst);
        const Surface packed = {'&BGA', 3040, 1904, 1, 12345, 0, 23658496};
        CHECK(!plan(q, &packed, hd, c) && c.from.pixels == 94208 && c.from.stride == 12288 && c.from.flagPitch == 0x5c003 && !c.from.blueFirst && c.from.kind == Kind::eight);
        const Copy real = placed(c, 0x140000000, 0x180000000, 64);
        CHECK(real.from.flags == 0x140000000 && real.from.pixels == 0x140000000 + 94208 && !real.to.flags && baldur_gputurn::usable(real));
        const Surface loose = {'&BGA', 3040, 1904, 1, 0, 0, 23412736}, wide = {'&RhA', 3040, 1904, 1, 0, 0, 24576ull * 1904 + 8192};       // too little room for flags: rows
        CHECK(!plan(q, &loose, hd, c) && !c.from.flagPitch && c.from.blueFirst && c.from.stride == 12288);
        CHECK(!plan(q, &wide, hd, c) && c.from.kind == Kind::half && !c.from.flagPitch && c.from.stride == 24320);
        Surface moved = packed;
        moved.base = 64;
        CHECK(why(q, &moved, hd) == "a compressed surface's memory");
        // Into a compressed one: the whole of it and a part.
        Request back = kWhole;
        back.targetWidth = 3040, back.targetHeight = 1904;
        CHECK(!plan(back, &from, packed, c) && c.to.flagPitch == 0x5c003 && !c.to.blueFirst && placed(c, 0, 0x1000000, 64).to.flags == 0x1000000);
        // Two ranges of colours are not mixed.
        const Surface extended = rows('w30r', 1920, 1080), source = rows('w30r', 3040, 1904);
        CHECK(!plan(q, &source, extended, c) && why(q, &half, extended) == "two ranges of colours" && why(q, &source, hd) == "two ranges of colours");
    }
    puts("ok  the surfaces' formats");
    {   // The border: black, without a source.
        Request q = kPart;
        q.options |= 1ull << 49, q.alpha = 0xffff;
        CHECK(!plan(q, nullptr, to, c) && c.fill && same(c.target, 4, 8, 100, 50) && baldur_gputurn::usable(placed(c, 0, 0x150000000, 64)));
        q.to[2] = 317;
        CHECK(why(q, nullptr, to) == "the part to write");
        q.to[2] = 316;
        CHECK(why(q, nullptr, to).empty());
        q.green = 1;
        CHECK(why(q, nullptr, to) == "a border that is not black");
        q.green = 0;
        CHECK(why(q, nullptr, rows('w30r', 320, 240)) == "a border in a wide format");
        CHECK(why(kPart, nullptr, to) == "a surface's size");
    }
    {   // Not known here: refused.
        for (int bit = 0; bit < 64; ++bit) {
            Request q = kWhole;
            q.options = 1ull << bit;
            const bool known = bit == 7 || bit == 8 || bit == 12 || bit == 13 || bit == 49 || bit == 52 || bit == 53;
            CHECK(why(q, &from, to) == (known ? "" : "its options"));
        }
        auto changed = [&](uint32_t offset, uint32_t value) { Request q = kPart; memcpy(reinterpret_cast<char *>(&q) + offset, &value, 4); return why(q, &from, to); };
        CHECK(changed(0x50, 1) == "its options" && changed(0x58, 1) == "its options");                                       // swaps
        for (unsigned i = 0; i < 4; ++i)
            CHECK(changed(0x110 + i * 0x28, 1) == "a colour conversion" && changed(0x124 + i * 0x28, 1) == "a colour conversion" && changed(0x114 + i * 0x28, 1).empty());
        CHECK(changed(0x48, 639) == "a surface's size" && changed(0x4c, 401) == "a surface's size" && changed(0x70, 321) == "a surface's size" && changed(0x74, 1) == "a surface's size");
        CHECK(changed(0x2c, 1) == "the part to read" && changed(0x3c, 0xffffffff) == "the part to read" && changed(0x38, 630 << 16) == "the part to read");
        CHECK(changed(0x38, 629 << 16).empty() && changed(0x40, 380 << 16).empty() && changed(0x40, (380 << 16) + 0x8000) == "the part to read");
        CHECK(changed(0x60, 220).empty() && changed(0x60, 221) == "the part to write" && changed(0x60, 0xffffffff) == "the part to write" &&
              changed(0x68, 0) == "the part to write" && changed(0x6c, 0xfffffff8) == "the part to write");
        for (uint32_t format : {uint32_t('420v'), uint32_t('&8v0'), uint32_t('&w3r'), uint32_t('RGBA'), 0u}) {
            Surface odd = from;
            odd.format = format;
            CHECK(why(kWhole, &odd, to) == "a surface's format");
        }
        Surface odd = from;
        odd.planes = 2;
        CHECK(why(kWhole, &odd, to) == "several planes");
        odd = from, odd.planes = 1;
        CHECK(why(kWhole, &odd, to) == "a surface's rows");
        odd = from, odd.rowBytes = 2564;
        CHECK(why(kWhole, &odd, to) == "a surface's memory" || why(kWhole, &odd, to) == "rows the engine cannot read");
        odd.bytes += 16384;
        CHECK(why(kWhole, &odd, to) == "rows the engine cannot read");
        odd = from, odd.base = ~0ull;
        CHECK(why(kWhole, &odd, to) == "a surface's rows");
        odd = from, odd.rowBytes = 1ull << 40;
        CHECK(why(kWhole, &odd, to) == "a surface's rows");
    }
    puts("ok  what is refused");
    {   // The values that tell the roundings apart; 20 million pairs were compared with Apple's own code when MirrorFixed.h was written.
        constexpr int64_t one = 1ll << 32;
        const struct {int64_t a, b, is;} known[] = {{one, one, one}, {one * 3 / 2, one * -2, one * -3}, {1, one / 2, 0}, {-1, one / 2, 0}, {-3, one / 2, -1}, {3, one / 2, 1},
            {-1, one - 1, 0}, {-one - 1, one - 1, -one + 1}, {one * 1000, one * -1000, one * -1000000}, {0, -one, 0}};
        for (const auto &k : known) CHECK(Fx64_t{k.a}.multiply({k.b}).value == k.is && Fx64_t{k.b}.multiply({k.a}).value == k.is);
    }
    puts("ok  fixed point");
}
