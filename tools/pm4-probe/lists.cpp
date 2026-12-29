// The Metal driver's own code, on the Mac: texture layouts, and command lists for the Adreno 840.
//   lists table BASE                    the cases as lines for clears.rs; every texture at BASE
//   lists emit TABLE BATCH_DIR OUT      one file of command lists for pm4_probe
#include <cinttypes>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <sstream>
#include <string>
#include <vector>
#include "native_metal/resource_contract.h"
#include "pm4_a740/pm4_a740_cabi.h"
#include "pm4_a740/ubwc_a740.h"
#include "pm4_a8xx/pm4_a8xx_cabi.h"

namespace {
const struct { const char *name; unsigned format, cpp; } kFormats[] = {
    {"a8", 1, 1}, {"r8", 10, 1}, {"r16", 20, 2}, {"r16f", 25, 2}, {"rg8", 30, 2}, {"b5g6r5", 40, 2}, {"r32f", 55, 4}, {"rg16f", 65, 4},
    {"rgba8", 70, 4}, {"rgba8s", 71, 4}, {"bgra8", 80, 4}, {"bgra8s", 81, 4}, {"rgb10a2", 90, 4}, {"rg11b10f", 92, 4}, {"rgb9e5", 93, 4},
    {"rg32f", 105, 8}, {"rgba16f", 115, 8}, {"rgba32f", 125, 16},
};
// Depth and stencil textures: each one cleared alone and together with an rgba8 colour texture kColourAt behind it.
const struct { const char *name; unsigned format; } kDepths[] = {{"z16", 250}, {"z32", 252}, {"s8", 253}, {"z24s8", 255}, {"z32s8", 260}};
const unsigned kDepthSizes[][2] = {{300, 150}, {1280, 720}, {2048, 2048}, {512, 512}, {64, 64}, {16, 16}, {4, 4}, {1, 1}};
constexpr uint64_t kColourAt = 64ull << 20;
const unsigned kSizes[][2] = {{512, 512}, {2048, 2048}, {3040, 1904}, {960, 540}, {256, 256}, {257, 131}, {64, 64}, {32, 32}, {16, 16}, {4, 4}, {1, 1}};

// Stride and bytes of a texture, or no bytes when the driver has no such layout.
struct Room { uint64_t stride = 0, bytes = 0; };
Room room(unsigned format, unsigned cpp, unsigned layout, unsigned w, unsigned h)
{
    NmA740Tiled63Layout t{};
    NmA740Ubwc4Layout u{};
    Room r;
    if (layout == 0) r.stride = (uint64_t(w) * cpp + 63) & ~63ull, r.bytes = r.stride * h;
    else if (layout == 3 && nm_a740_compute_tiled63_layout(w, h, format, 1, 1, &t) == NM_EMIT_OK) r = {t.pixel_pitch, t.total_bo_bytes};
    else if (layout == 1 && nm_a740_compute_ubwc4_layout(w, h, format, 1, 1, 1, &u) == NM_EMIT_OK) r = {u.pixel_pitch, u.total_bo_bytes};
    r.bytes = (r.bytes + 4095) & ~4095ull;
    return r;
}
const char *kLayouts[] = {"linear", "ubwc", "", "tiled"};
void row(const char *prefix, const char *name, unsigned format, unsigned layout, const unsigned *s, Room t, uint64_t base, Room colour)
{
    if (t.bytes)
        std::printf("%s%s-%s-%ux%u %u %u %u %u %" PRIu64 " %" PRIu64 " %" PRIu64 " %" PRIu64 " %" PRIu64 "\n", prefix, name, kLayouts[layout], s[0], s[1],
                    format, layout, s[0], s[1], t.stride, t.bytes, base, colour.stride, colour.bytes);
}
int table(uint64_t base)
{
    for (const auto &s : kDepthSizes)
        for (const auto &d : kDepths)
            for (unsigned layout : {3u, 1u}) {
                row("", d.name, d.format, layout, s, room(d.format, 0, layout, s[0], s[1]), base, {});
                row("c+", d.name, d.format, layout, s, room(d.format, 0, layout, s[0], s[1]), base, room(70, 4, 1, s[0], s[1]));
            }
    for (const auto &s : kSizes)
        for (const auto &f : kFormats)
            for (unsigned layout : {0u, 3u, 1u}) row("", f.name, f.format, layout, s, room(f.format, f.cpp, layout, s[0], s[1]), base, {});
    return 0;
}

int emit(const char *tableFile, const std::string &dir, const char *out)
{
    std::ifstream lines(tableFile);
    std::ofstream file(out, std::ios::binary);
    std::string line;
    unsigned made = 0, failed = 0;
    while (std::getline(lines, line)) {
        std::istringstream in(line);
        std::string name; uint64_t v[7];
        in >> name; for (auto &x : v) in >> x;
        std::ifstream b(dir + "/" + name + ".batch", std::ios::binary);
        if (!b) continue;
        std::vector<uint8_t> batch((std::istreambuf_iterator<char>(b)), {});
        NmPm4SegmentedResult r{};
        const NmPm4EmitConfig config{4096, 256, 1024, 128, NM_ADRENO840_CHIP_ID, 0};
        const NmEmitStatus st = nm_pm4_a8xx_emit_batch(batch.data(), batch.size(), 7, &config, &r);
        if (st != NM_EMIT_OK || r.segment_count != 1 || r.ib2_word_count) {
            std::printf("%s: not emitted (%d)\n", name.c_str(), int(st)), ++failed;
            continue;
        }
        char head[64] = {};
        std::snprintf(head, 48, "%s", name.c_str());
        const uint64_t tail[2] = {r.word_count, v[5]};
        std::memcpy(head + 48, tail, 16);
        file.write(head, 64);
        file.write(reinterpret_cast<const char *>(r.words), std::streamsize(r.word_count) * 4);
        ++made;
    }
    std::printf("%u command lists, %u not emitted\n", made, failed);
    return 0;
}
}  // namespace

int main(int argc, char **argv)
{
    if (argc == 3 && !std::strcmp(argv[1], "table")) return table(std::strtoull(argv[2], nullptr, 0));
    if (argc == 5 && !std::strcmp(argv[1], "emit")) return emit(argv[2], argv[3], argv[4]);
    std::fprintf(stderr, "lists table BASE | lists emit TABLE BATCH_DIR OUT\n");
    return 2;
}
