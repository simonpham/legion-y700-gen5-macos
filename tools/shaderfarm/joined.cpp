// joined FILE.metallib VERTEX FRAGMENT: compiles a pair of shaders and joins them as the driver does for a pipeline: which varyings go from one to the other, flat or spread over
// the triangle. A fragment shader with [[barycentric_coord]] gets a vertex shader that hands on its vertices' numbers; JOINED_PLAIN=1 leaves that out (then nothing may fit).
// Runs on this Mac: PROGRAM=joined build.sh OUT [OBJS].
#include "air_to_nir/air_to_nir_cabi.h"
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <vector>

int main(int count, char **words)
{
    if (count < 4) return 2;
    std::ifstream f(words[1], std::ios::binary); const std::vector<uint8_t> lib((std::istreambuf_iterator<char>(f)), {});
    NmAirCompiler *c = nullptr; if (nm_air_compiler_create(0x44050a31u, &c) != NM_AIR_OK) return 2;
    const auto compiled = [&](const char *name, uint32_t flags, NmAirCompiledShader &out) {
        NmAirCompileRequest r = {}; r.metallib_bytes = lib.data(); r.metallib_size = lib.size(); r.function_name = name;
        r.flags = NM_AIR_FLAG_ALLOW_FP16 | NM_AIR_FLAG_BINDLESS | NM_AIR_FLAG_TIER2_ARGBUF | flags;
        const NmAirStatus s = nm_air_compile(c, &r, &out);
        if (s != NM_AIR_OK) printf("refused %s: %s\n", name, out.error_detail_utf8 ? out.error_detail_utf8 : "no reason given");
        return s == NM_AIR_OK;
    };
    NmAirCompiledShader fs = {}, vs = {};
    if (!compiled(words[3], NM_AIR_FLAG_FS_DESC_SET_1, fs)) return 1;
    const bool numbers = nm_air_needs_corner_numbers(&fs.reflection) && !getenv("JOINED_PLAIN");
    if (!compiled(words[2], numbers ? NM_AIR_FLAG_CORNER_NUMBERS : 0u, vs)) return 1;
    NmAirVsFsLinkage l = {}; const NmAirStatus s = nm_air_link_vs_fs(&vs.reflection, &fs.reflection, &l);
    if (s != NM_AIR_OK) { printf("they don't fit together: %d\n", (int)s); return 1; }
    for (uint32_t i = 0; i < fs.reflection.input_count; ++i) {
        const NmAirIoSlot &in = fs.reflection.inputs[i];
        if (!in.bary || !in.compmask) continue;
        printf("%s mask %x %s\n", in.name[0] ? in.name : "(no name)", in.compmask, (l.vpc_interp_mode[in.inloc / 16] >> (in.inloc % 16 * 2) & 3) == 1 ? "flat" : "spread");
    }
    printf("joined: %u numbers a vertex\n", l.stride_in_vpc);
    return 0;
}
