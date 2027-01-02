// SPDX-License-Identifier: MIT
// The commands of GpuTurnPackets.h against the ones that NativeMetal's own writer (Turnip's) makes out of Mesa's register headers, word by word,
// for a full picture both ways round; and a 2D engine in software that carries the commands out as Mesa describes them, against PanelTurn.h.
// The reference words were printed by a program that called NativeMetal's writer; tests/reference.cpp prints the registers of a picture from Mesa's
// headers ("reference turn 3040 1904 90 7616"), and with "packed" those of a compressed one.
//   xcrun clang++ -std=c++20 -O2 -Wall -Wextra package/adreno840/tests/gpu_turn_packets.cpp -o /tmp/packets && /tmp/packets [file with all reference words] [the same for 270]
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iterator>
#include <map>
#include <vector>
#include "../GpuTurnPackets.h"
#include "../PackedPicture.h"
#include "../../BaldurGopDisplay/PanelTurn.h"
#define CHECK(ok) do { if (!(ok)) { printf("FAILED line %d: %s\n", __LINE__, #ok); exit(1); } } while (0)

static const uint32_t kReference[] = {     // from the draw state packet on, before the end's cache events
    0x70438003, 0x00040000, 0, 0, 0x70e50001, 0x0000000c, 0x488c0101, 0, 0x408c0001, 0x00f03003, 0x40850001, 0x00f03003, 0x48b2d201, 0x20000000, 0x40a9bf01, 0x0000f180,
    0x48b2c085, 0x00500030, 0x03b80be0, 0, 1, 0x00017c00, 0x48b2ca83, 0, 0, 0, 0x408c1704, 0x00000030, 0x10000000, 1, 0x00000077, 0x488c2083, 0, 0, 0,
    0x40850502, 0, 0x0bdf076f, 0x48850104, 0, 0x000bdf00, 0, 0x00076f00, 0x48850702, 0, 0x0bdf076f, 0x702c0001, 0x00000003,
    0x70460001, 0x21, 0x70460001, 0x20, 0x70460001, 0x31, 0x70460001, 0x1a, 0x70928000, 0x70268000};

// A compressed picture's, turned for the panel and copied for the monitor.
struct Register {uint32_t at, value;};
static const Register kPackedTurn[] = {{0x8c00, 0x00f03003}, {0xb2c0, 0x00501330}, {0xb2c1, 0x03b80be0}, {0xb2c2, 0x00017000}, {0xb2c3, 1}, {0xb2c4, 0x00018000},
    {0xb2ca, 0}, {0xb2cb, 1}, {0xb2cc, 0x0005c003}, {0x8c17, 0x00000430}, {0x8c18, 0x10000000}, {0x8c19, 1}, {0x8c1a, 0x77}, {0x8506, 0x0bdf076f}};
static const Register kPackedCopy[] = {{0x8c00, 0x00f03000}, {0xb2c0, 0x00501330}, {0xb2c1, 0x04380f00}, {0xb2c2, 0x00022000}, {0xb2c3, 1}, {0xb2c4, 0x0001e000},
    {0xb2ca, 0}, {0xb2cb, 1}, {0xb2cc, 0x00088004}, {0x8c17, 0x00000430}, {0x8c18, 0x10000000}, {0x8c19, 1}, {0x8c1a, 0xf0}, {0x8506, 0x086f0eff}};

// Copies of two sizes ("reference copies").
static const Register kShrunk[] = {     // the screen, packed, onto plain rows of another shape
    {0x8c00, 0xf03000}, {0xa9bf, 0xf180}, {0xb2c0, 0x511330}, {0xb2c1, 0x3b80be0}, {0xb2c2, 0x17000}, {0xb2c3, 0x1}, {0xb2c4, 0x18000}, {0xb2ca, 0x0}, {0xb2cb, 0x1},
    {0xb2cc, 0x5c003}, {0x8501, 0x0}, {0x8502, 0xbdf00}, {0x8503, 0x0}, {0x8504, 0x76f00}, {0x8c17, 0x430}, {0x8c18, 0x10000000}, {0x8c19, 0x1}, {0x8c1a, 0x78},
    {0x8c20, 0x0}, {0x8c21, 0x0}, {0x8c22, 0x0}, {0x8505, 0x62}, {0x8506, 0x437071d}, {0x8507, 0x62}, {0x8508, 0x437071d}};
static const Register kPart[] = {     // a part with ten bits onto a packed picture
    {0x8c00, 0xf03000}, {0xa9bf, 0xf180}, {0xb2c0, 0x510436}, {0xb2c1, 0x1800556}, {0xb2c2, 0x0}, {0xb2c3, 0x1}, {0xb2c4, 0xac00}, {0xb2ca, 0x0}, {0xb2cb, 0x0},
    {0xb2cc, 0x0}, {0x8501, 0xa00}, {0x8502, 0x3f100}, {0x8503, 0x1400}, {0x8504, 0x2cf00}, {0x8c17, 0x1330}, {0x8c18, 0x10006000}, {0x8c19, 0x1}, {0x8c1a, 0x50},
    {0x8c20, 0x10000000}, {0x8c21, 0x1}, {0x8c22, 0x18002}, {0x8505, 0x0}, {0x8506, 0x2cf04ff}, {0x8507, 0x0}, {0x8508, 0x2cf04ff}};
static const Register kHalves[] = {     // half floats onto ten bits
    {0x8c00, 0x3f03700}, {0xa9bf, 0xf310}, {0xb2c0, 0x510062}, {0xb2c1, 0x1800556}, {0xb2c2, 0x0}, {0xb2c3, 0x1}, {0xb2c4, 0x15600}, {0xb2ca, 0x0}, {0xb2cb, 0x0},
    {0xb2cc, 0x0}, {0x8501, 0x0}, {0x8502, 0x55500}, {0x8503, 0x0}, {0x8504, 0x2ff00}, {0x8c17, 0x437}, {0x8c18, 0x10000000}, {0x8c19, 0x1}, {0x8c1a, 0x78},
    {0x8c20, 0x0}, {0x8c21, 0x0}, {0x8c22, 0x0}, {0x8505, 0x0}, {0x8506, 0x437077f}, {0x8507, 0x0}, {0x8508, 0x437077f}};
static const Register kBorderHalf[] = {     // a black border, half floats
    {0x8c00, 0x3f06280}, {0xa9bf, 0xf310}, {0x8c2c, 0x0}, {0x8c2d, 0x0}, {0x8c2e, 0x0}, {0x8c2f, 0x3c00}, {0x8c17, 0x62}, {0x8c18, 0x10000000}, {0x8c19, 0x1},
    {0x8c1a, 0xf0}, {0x8c20, 0x0}, {0x8c21, 0x0}, {0x8c22, 0x0}, {0x8505, 0x71e}, {0x8506, 0x437077f}, {0x8507, 0x71e}, {0x8508, 0x437077f}};
static const Register kBorder[] = {     // a black border, eight bits
    {0x8c00, 0xf03080}, {0xa9bf, 0xf180}, {0x8c2c, 0x0}, {0x8c2d, 0x0}, {0x8c2e, 0x0}, {0x8c2f, 0xff}, {0x8c17, 0x430}, {0x8c18, 0x10000000}, {0x8c19, 0x1},
    {0x8c1a, 0x78}, {0x8c20, 0x0}, {0x8c21, 0x0}, {0x8c22, 0x0}, {0x8505, 0x0}, {0x8506, 0x4370061}, {0x8507, 0x0}, {0x8508, 0x4370061}};

// Takes the commands apart again as the CP does and says what the 2D engine was told.
static std::map<uint32_t, uint32_t> registers;
static uint32_t blits, stamps[2], gEvents;
static void parse(const uint32_t *w, uint32_t n)
{
    registers.clear(), blits = gEvents = 0;
    uint32_t stamp = 0;
    auto parity = [](uint32_t v) { return uint32_t(__builtin_popcount(v) + 1) & 1; };
    for (uint32_t i = 0; i < n;) {
        const uint32_t h = w[i++];
        if (h >> 28 == 4) {
            const uint32_t count = h & 0x7f, reg = h >> 8 & 0x3ffff;
            CHECK((h >> 7 & 1) == parity(count) && (h >> 27 & 1) == parity(reg) && count && i + count <= n);
            for (uint32_t k = 0; k < count; ++k) registers[reg + k] = w[i + k];
            i += count;
        } else {
            CHECK(h >> 28 == 7);
            const uint32_t count = h & 0x3fff, op = h >> 16 & 0x7f;
            CHECK((h >> 15 & 1) == parity(count) && (h >> 23 & 1) == parity(op) && i + count <= n);
            if (op == 0x2c) ++blits, gEvents = 0;
            if (op == 0x46) ++gEvents;
            if (op == 0x3e) {
                CHECK(stamp < 2 && count == 3 && w[i] == (0x08e7u | 2 << 18 | 1 << 30));
                stamps[stamp++] = w[i + 1];
            }
            i += count;
        }
    }
    CHECK(stamp == 2);
}

int main(int count, char **names)
{
    using namespace baldur_gputurn;
    std::vector<uint32_t> words(kWords + 16, 0xeeeeeeee);
    const Blit full = {0x100000000, 0x110000000, 12160, 7616, 3040, 1904, 90, 0x120004000};
    for (uint32_t turn : {90u, 270u}) {
        Blit b = full;
        b.turn = turn;
        const uint32_t n = build(b, words.data()), before = sizeof kPreamble / 4;
        CHECK(n && n <= kWords && words[n] == 0xeeeeeeee && !memcmp(words.data(), kPreamble, sizeof kPreamble));
        // before the reference's words: idle, the first time; behind them: the second time.
        const uint32_t from = before + 1 + 4, size = sizeof kReference / 4;
        for (uint32_t i = 0; i < size; ++i) {
            const uint32_t want = turn == 270 && (i == 9 || i == 11) ? 0x00f03001 : kReference[i];
            if (words[from + i] != want) return printf("FAILED: turn %u, word %u is %08x, not %08x\n", turn, i, words[from + i], want), 1;
        }
        CHECK(words[before] == 0x70268000 && n == from + size + 5);
        if (const int file = turn == 90 ? 1 : 2; count > file) {       // all of it, against a fresh print
            FILE *f = fopen(names[file], "r");
            CHECK(f);
            std::vector<uint32_t> all;
            for (uint32_t v; fscanf(f, "%x", &v) == 1;) all.push_back(v);
            fclose(f);
            CHECK(all.size() == before + size && !memcmp(all.data(), kPreamble, sizeof kPreamble) && !memcmp(&all[before], &words[from], size * 4));
            printf("turn %u: all %zu words as Mesa's headers and NativeMetal's writer make them\n", turn, all.size());
        }
    }
    // What cannot be done is refused.
    for (int i = 0; i < 12; ++i) {
        Blit b = full;
        (i == 0 ? b.picture : i == 1 ? b.panel : b.times) += i < 2 ? 32 : i == 2 ? 4 : 0;
        if (i == 3) b.pictureStride = 12160 - 64;
        if (i == 4) b.pictureStride = 12161;
        if (i == 5) b.panelStride = 7616 - 64;
        if (i == 6) b.turn = 1;
        if (i == 7) b.turn = 180;
        if (i == 8) b.width = 16385, b.pictureStride = 65600;
        if (i == 9) b.height = 0;
        if (i == 10) b.panel = 0;
        CHECK((build(b, words.data()) == 0) == (i != 11));
    }
    // Carried out in software. ROTATE_90 is clockwise, ROTATE_270 the other way (Vulkan's names, which Turnip hands through).
    for (uint32_t turn : {90u, 270u}) {
        const uint32_t w = 336, h = 208, ps = 1408, ts = 896;
        std::vector<uint32_t> picture(ps / 4 * h), panel(ts / 4 * w, 0xdeadbeef), want = panel;
        for (uint32_t &p : picture) p = uint32_t(random());
        parse(words.data(), build({0x40000, 0x80000, ps, ts, w, h, turn, 0x1000}, words.data()));
        auto &r = registers;
        CHECK(blits == 1 && gEvents == 4 && stamps[0] == 0x1000 && stamps[1] == 0x1008);
        CHECK(r[0x8c00] == r[0x8500] && (r[0x8c00] >> 20 & 15) == 15 && (r[0x8c00] >> 8 & 0xff) == 0x30 && (r[0xb2c0] & 0xff) == 0x30 && (r[0x8c17] & 0xff) == 0x30);
        CHECK(r[0xb2c2] == 0x40000 && !r[0xb2c3] && r[0x8c18] == 0x80000 && !r[0x8c19] && r[0xb2c4] >> 3 == ps && r[0x8c1a] << 6 == ts);
        const uint32_t sw = r[0xb2c1] & 0x7fff, sh = r[0xb2c1] >> 15 & 0x7fff;
        const uint32_t x0 = r[0x8505] & 0x3fff, y0 = r[0x8505] >> 16, x1 = r[0x8506] & 0x3fff, y1 = r[0x8506] >> 16;
        CHECK(sw == w && sh == h && r[0x8501] == 0 && r[0x8502] >> 8 == w - 1 && r[0x8503] == 0 && r[0x8504] >> 8 == h - 1);
        CHECK(!x0 && !y0 && x1 == h - 1 && y1 == w - 1 && r[0x8507] == r[0x8505] && r[0x8508] == r[0x8506]);
        for (uint32_t y = y0; y <= y1; ++y)
            for (uint32_t x = x0; x <= x1; ++x) {
                const uint32_t way = r[0x8c00] & 7;
                CHECK(way == 1 || way == 3);
                const uint32_t sx = way == 1 ? y : w - 1 - y, sy = way == 1 ? h - 1 - x : x;
                panel[y * ts / 4 + x] = picture[sy * ps / 4 + sx];
            }
        const baldur_turn::Job job = {reinterpret_cast<uint8_t *>(picture.data()), ps, reinterpret_cast<uint8_t *>(want.data()), ts, w, h, turn, false};
        for (uint32_t b = 0; b < baldur_turn::bands(job); ++b) baldur_turn::band(job, b);
        CHECK(panel == want);
    }
    // Not turned: the monitor's copy, 3840 x 2160 as macOS draws it, and a small one carried out.
    {
        const Blit b = {0x100000000, 0x110000000, 15360, 15360, 3840, 2160, 0, 0x120004000};
        CHECK(build(b, words.data()) && !build({0x100000000, 0x110000000, 5504, 5464, 1366, 768, 0, 0x120004000}, words.data()));
        const uint32_t w = 336, h = 208, ps = 1408, ts = 1344;
        std::vector<uint32_t> picture(ps / 4 * h), frame(ts / 4 * h, 0xdeadbeef);
        for (uint32_t &p : picture) p = uint32_t(random());
        parse(words.data(), build({0x40000, 0x80000, ps, ts, w, h, 0, 0x1000}, words.data()));
        auto &r = registers;
        CHECK(blits == 1 && !(r[0x8c00] & 7) && r[0x8c00] == r[0x8500] && r[0x8506] == ((w - 1) | (h - 1) << 16) && r[0x8508] == r[0x8506]);
        CHECK((r[0xb2c1] & 0x7fff) == w && (r[0xb2c1] >> 15 & 0x7fff) == h && r[0x8502] >> 8 == w - 1 && r[0x8504] >> 8 == h - 1 && r[0x8c1a] << 6 == ts);
        for (uint32_t y = 0; y <= r[0x8506] >> 16; ++y)
            for (uint32_t x = 0; x <= (r[0x8506] & 0x3fff); ++x) frame.at(y * ts / 4 + x) = picture[y * ps / 4 + x];
        for (uint32_t y = 0; y < h; ++y) CHECK(!memcmp(&frame[y * ts / 4], &picture[y * ps / 4], w * 4));
    }
    // Compressed pictures as PackedPicture.h describes them: every register as Mesa's headers make it, and the rest as for a plain one.
    {
        baldur_packed::Picture laid;
        CHECK(baldur_packed::find(baldur_packed::kBgra, 3040, 1904, 1u << 25, laid) && laid.compressed);
        Blit b = {0x100000000 + laid.pixels, 0x110000000, laid.stride, 7616, 3040, 1904, 90, 0x120004000, 0x100000000, laid.flagPitch};
        parse(words.data(), build(b, words.data()));
        for (const Register &r : kPackedTurn) if (registers.at(r.at) != r.value) return printf("FAILED: register %#x is %08x, not %08x\n", r.at, registers[r.at], r.value), 1;
        const auto turned = registers;
        parse(words.data(), build(full, words.data()));
        for (const auto &[at, value] : registers) {
            bool named = false;
            for (const Register &r : kPackedTurn) named = named || r.at == at;
            CHECK(named || turned.at(at) == value);
        }
        CHECK(turned.size() == registers.size() && blits == 1);
        CHECK(baldur_packed::find(baldur_packed::kBgra, 3840, 2160, 1u << 26, laid) && laid.compressed);
        b = {0x100000000 + laid.pixels, 0x110000000, laid.stride, 15360, 3840, 2160, 0, 0x120004000, 0x100000000, laid.flagPitch};
        parse(words.data(), build(b, words.data()));
        for (const Register &r : kPackedCopy) if (registers.at(r.at) != r.value) return printf("FAILED: register %#x is %08x, not %08x\n", r.at, registers[r.at], r.value), 1;
        for (int i = 0; i < 6; ++i) {
            Blit bad = b;
            if (i == 0) bad.flags += 64;
            if (i == 1) bad.picture += 64;
            if (i == 2) bad.flagPitch = 0;
            if (i == 3) bad.pictureStride += 64;
            if (i == 4) bad.width = 15;
            CHECK((build(bad, words.data()) == 0) == (i != 5));
        }
    }
    // Two sizes, other formats, a part, a border: every register as Mesa's headers make it, and no other one that says something.
    {
        const uint64_t a = 0x100000000, b = 0x110000000, times = 0x120004000;
        baldur_packed::Picture screen, small;
        CHECK(baldur_packed::find(baldur_packed::kBgra, 3040, 1904, 1u << 25, screen) && screen.compressed && baldur_packed::find(baldur_packed::kBgra, 1280, 720, 1u << 23, small) && small.compressed);
        const Side packed = {a + screen.pixels, screen.stride, 3040, 1904, Kind::eight, false, a, screen.flagPitch}, rows = {b, 7680, 1920, 1080, Kind::eight, true};
        const Side ten = {a, 5504, 1366, 768, Kind::ten, true}, half = {a, 10944, 1366, 768, Kind::half, false}, wide = {b, 15360, 1920, 1080, Kind::half, false};
        const Side tiles = {b + small.pixels, small.stride, 1280, 720, Kind::eight, false, b, small.flagPitch}, tenRows = {b, 7680, 1920, 1080, Kind::ten, true};
        const auto as = [&](const Copy &c, const Register *want, size_t count) {
            const uint32_t n = build(c, words.data());
            CHECK(n && n <= kWords && words[n] == 0xeeeeeeee);
            parse(words.data(), n);
            for (size_t i = 0; i < count; ++i) if (!registers.count(want[i].at) || registers[want[i].at] != want[i].value)
                return printf("FAILED: register %#x is %08x, not %08x\n", want[i].at, registers[want[i].at], want[i].value), false;
            unsigned others = 0;                                        // the same word for the rasteriser, the texture's type, nothing blended
            CHECK(registers[0x8500] == registers[0x8c00] && registers[0xb2d2] == 1u << 29 && !registers[0x8c01]);
            for (const auto &[at, value] : registers) others += at == 0x8500 || at == 0xb2d2 || at == 0x8c01;
            std::vector<uint32_t> preamble(kPreamble, kPreamble + sizeof kPreamble / 4);
            size_t first = 0;
            for (uint32_t i = 0; i < preamble.size();) { const uint32_t h = preamble[i++]; if (h >> 28 == 4) first += h & 0x7f, i += h & 0x7f; else i += h & 0x3fff; }
            CHECK(registers.size() <= first + count + others && blits == 1 && gEvents == 4);
            for (auto &w : words) w = 0xeeeeeeee;
            return true;
        };
        const Copy shrunk = {packed, rows, {0, 0, 3040, 1904}, {98, 0, 1724, 1080}, true, false, 0, times}, border = {{}, wide, {}, {1822, 0, 98, 1080}, false, true, 0, times};
        if (!as(shrunk, kShrunk, std::size(kShrunk)) || !as({ten, tiles, {10, 20, 1000, 700}, {0, 0, 1280, 720}, true, false, 0, times}, kPart, std::size(kPart)) ||
            !as({half, tenRows, {0, 0, 1366, 768}, {0, 0, 1920, 1080}, true, false, 0, times}, kHalves, std::size(kHalves)) || !as(border, kBorderHalf, std::size(kBorderHalf)) ||
            !as({{}, rows, {}, {0, 0, 98, 1080}, false, true, 0, times}, kBorder, std::size(kBorder))) return 1;
        CHECK(!registers.count(0xb2c0) && !registers.count(0x8501));    // a border reads nothing
        for (int i = 0; i < 17; ++i) {
            Copy c = i < 13 ? shrunk : border;
            if (i == 0) c.target.width = 1823;
            if (i == 1) c.target.x = 1920;
            if (i == 2) c.target.height = 0;
            if (i == 3) c.source.width = 3041;
            if (i == 4) c.source.y = 1;
            if (i == 5) c.source.height = ~0u;
            if (i == 6) c.to.stride = 7616;
            if (i == 7) c.to.pixels += 32;
            if (i == 8) c.from.blueFirst = true;
            if (i == 9) c.from.kind = Kind::ten;
            if (i == 10) c.turn = 180;
            if (i == 11) c.times += 4;
            if (i == 13) c.turn = 90;
            if (i == 14) c.to.stride = 7680;
            if (i == 15) c.to.pixels = 0;
            CHECK((build(c, words.data()) == 0) == (i != 12 && i != 16));
        }
    }
    puts("ok");
}
