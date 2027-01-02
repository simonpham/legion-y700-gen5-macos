// SPDX-License-Identifier: MIT
// Prints what gpu_turn_packets.cpp and packed_picture.cpp compare with, made by NativeMetal's own layout function and Mesa's generated register headers
// (both as our Metal driver is built from them), so that nothing in those tests is copied from the code they test. Needs the driver's sources:
//   N=<...>/work/nm213/nm/cpp; xcrun clang++ -std=c++20 -DNM_PM4_CHIP=A8XX -DNM_PM4_GEN8=1 -I$N/../schema/include -I$N/pm4-a740/include
//     -I$N/pm4-a740/third_party/mesa-registers/generated -I$N/pm4-a8xx/include package/adreno840/tests/reference.cpp $N/pm4-a740/src/ubwc_a740.cpp -o /tmp/reference
//   /tmp/reference layout                         the sizes in packed_picture.cpp
//   /tmp/reference turn W H TURN STRIDE [packed]  the 2D engine's registers for one picture at 0x100000000 onto 0x110000000
//   /tmp/reference copies                         the same for the five copies of two sizes in gpu_turn_packets.cpp
#include "pm4_a740/ib_writer.hpp"
#include "pm4_a740/ubwc_a740.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>

template <class R> static void one(const R &r) { printf("%05x %08x\n", unsigned(r.reg), unsigned(r.value)); }

struct Side {uint64_t at; uint32_t width, height; a6xx_format format; bool packed; a3xx_color_swap swap;};
static void copy(const char *name, const Side *from, const Side &to, uint32_t toStride, uint32_t fromStride, const uint32_t (&source)[4], const uint32_t (&target)[4])
{
    printf("// %s\n", name);
    const bool eight = to.format == FMT6_8_8_8_8_UNORM;
    NmA740Ubwc4Layout l{};
    const auto place = [&](const Side &s) { if (s.packed) (void)nm_a740_compute_ubwc4_layout(s.width, s.height, NM_FMT_BGRA8_UNORM, 1, 1, 1, &l); };
    const auto two = [](unsigned reg, uint64_t v) { printf("%05x %08x\n%05x %08x\n", reg, unsigned(v), reg + 1, unsigned(v >> 32)); };
    one(A6XX_RB_A2D_BLT_CNTL(.rotate = ROTATE_0, .solid_color = !from, .color_format = to.format, .mask = 0xF, .ifmt = eight ? R2D_UNORM8 : R2D_FLOAT16, .raster_mode = TYPE_TILED));
    one(SP_A2D_OUTPUT_INFO(NM_PM4_CHIP, .ifmt_type = OUTPUT_IFMT_2D_FLOAT, .color_format = eight ? FMT6_8_8_8_8_UNORM : FMT6_16_16_16_16_FLOAT, .mask = 0xF));
    if (from) {
        place(*from);
        const a6xx_format read = from->format;
        one(TPL1_A2D_SRC_TEXTURE_INFO(NM_PM4_CHIP, .color_format = read, .tile_mode = from->packed ? TILE6_3 : TILE6_LINEAR, .color_swap = from->swap, .flags = from->packed,
                                      .samples = MSAA_ONE, .filter = true, .unk20 = true, .unk22 = true));
        one(TPL1_A2D_SRC_TEXTURE_SIZE(NM_PM4_CHIP, .width = from->width, .height = from->height));
        two(__TPL1_A2D_SRC_TEXTURE_BASE<NM_PM4_CHIP>({}).reg, from->at + (from->packed ? l.pixel_offset : 0));
        one(TPL1_A2D_SRC_TEXTURE_PITCH(NM_PM4_CHIP, .pitch = from->packed ? l.pixel_pitch : fromStride));
        two(__TPL1_A2D_SRC_TEXTURE_FLAG_BASE<NM_PM4_CHIP>({}).reg, from->packed ? from->at : 0);
        printf("%05x %08x\n", unsigned(__TPL1_A2D_SRC_TEXTURE_FLAG_BASE<NM_PM4_CHIP>({}).reg) + 2, from->packed ? l.flag_pitch_reg_val : 0);
        one(GRAS_A2D_SRC_XMIN(NM_PM4_CHIP, int32_t(source[0])));
        one(GRAS_A2D_SRC_XMAX(NM_PM4_CHIP, int32_t(source[0] + source[2] - 1)));
        one(GRAS_A2D_SRC_YMIN(NM_PM4_CHIP, int32_t(source[1])));
        one(GRAS_A2D_SRC_YMAX(NM_PM4_CHIP, int32_t(source[1] + source[3] - 1)));
    } else {
        // Turnip's r2d_clear_value for black that covers: one in eight bits, or as a half float.
        for (unsigned i = 0; i < 4; ++i) printf("%05x %08x\n", REG_A6XX_RB_A2D_CLEAR_COLOR_DW0 + i, i < 3 ? 0 : eight ? 255 : 0x3c00);
    }
    place(to);
    one(A6XX_RB_A2D_DEST_BUFFER_INFO(.color_format = to.format, .tile_mode = to.packed ? TILE6_3 : TILE6_LINEAR, .color_swap = to.swap, .flags = to.packed, .samples = MSAA_ONE));
    two(REG_A6XX_RB_A2D_DEST_BUFFER_BASE, to.at + (to.packed ? l.pixel_offset : 0));
    one(A6XX_RB_A2D_DEST_BUFFER_PITCH(.rb_a2d_dest_buffer_pitch = to.packed ? l.pixel_pitch : toStride));
    two(REG_A6XX_RB_A2D_DEST_FLAG_BUFFER_BASE, to.packed ? to.at : 0);
    printf("%05x %08x\n", REG_A6XX_RB_A2D_DEST_FLAG_BUFFER_BASE + 2, to.packed ? l.flag_pitch_reg_val : 0);
    one(GRAS_A2D_DEST_TL(NM_PM4_CHIP, .x = target[0], .y = target[1]));
    one(GRAS_A2D_DEST_BR(NM_PM4_CHIP, .x = target[0] + target[2] - 1, .y = target[1] + target[3] - 1));
    one(GRAS_A2D_SCISSOR_TL(NM_PM4_CHIP, .x = target[0], .y = target[1]));
    one(GRAS_A2D_SCISSOR_BR(NM_PM4_CHIP, .x = target[0] + target[2] - 1, .y = target[1] + target[3] - 1));
}

int main(int count, char **words)
{
    if (count > 1 && !strcmp(words[1], "copies")) {
        const uint64_t a = 0x100000000, b = 0x110000000;
        const Side screen = {a, 3040, 1904, FMT6_8_8_8_8_UNORM, true, WZYX}, ten = {a, 1366, 768, FMT6_10_10_10_2_UNORM, false, WXYZ}, half = {a, 1366, 768, FMT6_16_16_16_16_FLOAT, false, WZYX};
        copy("the screen, packed, onto plain rows of another shape", &screen, {b, 1920, 1080, FMT6_8_8_8_8_UNORM, false, WXYZ}, 7680, 0, {0, 0, 3040, 1904}, {98, 0, 1724, 1080});
        copy("a part with ten bits onto a packed picture", &ten, {b, 1280, 720, FMT6_8_8_8_8_UNORM, true, WZYX}, 0, 5504, {10, 20, 1000, 700}, {0, 0, 1280, 720});
        copy("half floats onto ten bits", &half, {b, 1920, 1080, FMT6_10_10_10_2_UNORM_DEST, false, WXYZ}, 7680, 10944, {0, 0, 1366, 768}, {0, 0, 1920, 1080});
        copy("a black border, half floats", nullptr, {b, 1920, 1080, FMT6_16_16_16_16_FLOAT, false, WZYX}, 15360, 0, {0, 0, 0, 0}, {1822, 0, 98, 1080});
        copy("a black border, eight bits", nullptr, {b, 1920, 1080, FMT6_8_8_8_8_UNORM, false, WXYZ}, 7680, 0, {0, 0, 0, 0}, {0, 0, 98, 1080});
        return 0;
    }
    if (count > 1 && !strcmp(words[1], "layout")) {
        static const unsigned sizes[][2] = {{3040, 1904}, {1904, 3040}, {3840, 2160}, {5120, 2880}, {2560, 1440}, {1920, 1080}, {3024, 1964}, {1366, 768}, {1000, 777},
                                            {640, 480}, {257, 65}, {64, 16}, {17, 5}, {16, 1}};
        for (const auto &s : sizes) {
            NmA740Ubwc4Layout l{};
            if (nm_a740_compute_ubwc4_layout(s[0], s[1], NM_FMT_BGRA8_UNORM, 1, 1, 1, &l)) return printf("%ux%u: no layout\n", s[0], s[1]), 1;
            printf("    {%u, %u, %u, %llu, %u, %#x, %llu},\n", s[0], s[1], l.pixel_pitch, (unsigned long long)l.pixel_offset, l.flag_pitch, l.flag_pitch_reg_val,
                   (unsigned long long)l.total_bo_bytes);
        }
        return 0;
    }
    if (count < 6) return 2;
    const uint32_t w = uint32_t(atoi(words[2])), h = uint32_t(atoi(words[3])), turn = uint32_t(atoi(words[4])), to = uint32_t(atoi(words[5]));
    const bool packed = count > 6;
    const uint64_t from = 0x100000000, panel = 0x110000000;
    NmA740Ubwc4Layout l{};
    if (nm_a740_compute_ubwc4_layout(w, h, NM_FMT_BGRA8_UNORM, 1, 1, 1, &l)) return 1;
    const auto rotate = !turn ? ROTATE_0 : turn == 270 ? ROTATE_90 : ROTATE_270;            // PanelTurn.h counts the other way round
    const uint32_t outW = turn ? h : w, outH = turn ? w : h;
    // Tiles hold the channels in the chip's own order whatever the format is called; plain rows of BGRA are the swap WXYZ of it (Mesa's fd6_pipe2swap).
    one(A6XX_RB_A2D_BLT_CNTL(.rotate = rotate, .color_format = FMT6_8_8_8_8_UNORM, .mask = 0xF, .ifmt = R2D_UNORM8, .raster_mode = TYPE_TILED));
    one(TPL1_A2D_SRC_TEXTURE_INFO(NM_PM4_CHIP, .color_format = FMT6_8_8_8_8_UNORM, .tile_mode = packed ? TILE6_3 : TILE6_LINEAR, .color_swap = WZYX, .flags = packed,
                                  .samples = MSAA_ONE, .unk20 = true, .unk22 = true));
    one(TPL1_A2D_SRC_TEXTURE_SIZE(NM_PM4_CHIP, .width = w, .height = h));
    const uint64_t pixels = from + (packed ? l.pixel_offset : 0);
    const auto base = __TPL1_A2D_SRC_TEXTURE_BASE<NM_PM4_CHIP>({});
    printf("%05x %08x\n%05x %08x\n", unsigned(base.reg), unsigned(pixels), unsigned(base.reg) + 1, unsigned(pixels >> 32));
    one(TPL1_A2D_SRC_TEXTURE_PITCH(NM_PM4_CHIP, .pitch = packed ? l.pixel_pitch : w * 4));
    const auto flags = __TPL1_A2D_SRC_TEXTURE_FLAG_BASE<NM_PM4_CHIP>({});
    printf("%05x %08x\n%05x %08x\n%05x %08x\n", unsigned(flags.reg), packed ? unsigned(from) : 0, unsigned(flags.reg) + 1, packed ? unsigned(from >> 32) : 0, unsigned(flags.reg) + 2,
           packed ? l.flag_pitch_reg_val : 0);
    one(A6XX_RB_A2D_DEST_BUFFER_INFO(.color_format = FMT6_8_8_8_8_UNORM, .tile_mode = TILE6_LINEAR, .color_swap = packed ? WXYZ : WZYX, .samples = MSAA_ONE));
    printf("%05x %08x\n%05x %08x\n", 0x8c18, unsigned(panel), 0x8c19, unsigned(panel >> 32));
    one(A6XX_RB_A2D_DEST_BUFFER_PITCH(.rb_a2d_dest_buffer_pitch = to));
    one(GRAS_A2D_DEST_BR(NM_PM4_CHIP, .x = outW - 1, .y = outH - 1));
    return 0;
}
