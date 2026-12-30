// shaderfarm FILE.metallib...: compiles every function of these shader libraries with our compiler for the Adreno 840 and says which ones fail and why.
// Runs on this Mac (Apple silicon), needs no tablet and no GPU: build with build.sh. One line per failure, then a summary by reason. A function with constants
// that the program sets itself is compiled with every constant 0 (or false); with FARM_ONE=1 with every constant 1.
// FARM_ONLY=NAME: only the functions with NAME in their name. FARM_SHOW=1: their machine code, too.
#include "air_to_nir/air_to_nir_cabi.h"
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <string>
#include <unistd.h>
#include <sys/wait.h>
#include <vector>

static std::vector<uint8_t> file(const char *path)
{
    std::ifstream f(path, std::ios::binary | std::ios::ate);
    if (!f) return {};
    std::vector<uint8_t> d((size_t)f.tellg());
    f.seekg(0); f.read((char *)d.data(), (std::streamsize)d.size());
    return d;
}

// One element of a constant, and its 1.
static uint32_t oneOf(uint32_t base, uint8_t *to)
{
    const auto put = [&](auto value) { memcpy(to, &value, sizeof value); return uint32_t(sizeof value); };
    switch (base) {
    case NM_AIR_FC_BOOL: case NM_AIR_FC_INT8: case NM_AIR_FC_UINT8: return put(uint8_t(1));
    case NM_AIR_FC_INT16: case NM_AIR_FC_UINT16: return put(uint16_t(1));
    case NM_AIR_FC_HALF: return put(uint16_t(0x3c00));
    case NM_AIR_FC_BFLOAT: return put(uint16_t(0x3f80));
    case NM_AIR_FC_FLOAT: return put(1.0f);
    case NM_AIR_FC_INT64: case NM_AIR_FC_UINT64: return put(uint64_t(1));
    default: return put(uint32_t(1));
    }
}

int main(int count, char **words)
{
    const bool ones = getenv("FARM_ONE") != nullptr;
    const char *only = getenv("FARM_ONLY");
    const bool show = getenv("FARM_SHOW") != nullptr;
    setvbuf(stdout, nullptr, _IOLBF, 0);
    unsigned all = 0, bad = 0, slow = 0;
    std::map<std::string, unsigned> why;
    for (int w = 1; w < count; ++w) {
        // each library in a process of its own: a crash of the compiler is a result, too
        const std::vector<uint8_t> lib = file(words[w]);
        NmAirFunctionDesc *fs = nullptr; uint32_t n = 0;
        if (lib.empty() || nm_air_metallib_list_functions(lib.data(), lib.size(), 0, &fs, &n) != NM_AIR_OK) { printf("UNREADABLE %s\n", words[w]); continue; }
        uint32_t next = 0;
        while (next < n) {
            int p[2]; if (pipe(p)) return 2;
            fflush(stdout);
            const pid_t child = fork();
            if (!child) {
                close(p[0]);
                NmAirCompiler *c = nullptr;
                if (nm_air_compiler_create(0x44050a31u, &c) != NM_AIR_OK) _exit(3);
                NmAirMtlbIndex *index = nm_air_mtlb_index_create(lib.data(), lib.size());
                for (uint32_t i = next; i < n; ++i) {
                    if (only && !strstr(fs[i].name, only)) continue;
                    dprintf(p[1], "@%u\n", i);
                    alarm(20);
                    // what the program would set: 0, false
                    NmAirFuncConstInfo *cs = nullptr; uint32_t cn = 0;
                    std::vector<NmAirFuncConstValue> values;
                    if (nm_air_mtlb_index_list_function_constants(index, fs[i].name, &cs, &cn) == NM_AIR_OK)
                        for (uint32_t k = 0; k < cn; ++k) {
                            NmAirFuncConstValue v = {};
                            v.index = cs[k].index; v.type = cs[k].type;
                            const uint32_t parts = NM_AIR_FC_TYPE_COMPONENTS(cs[k].type) ? NM_AIR_FC_TYPE_COMPONENTS(cs[k].type) : 1;
                            for (uint32_t c = 0; c < parts && v.size + 8 <= sizeof v.data; ++c) v.size += oneOf(NM_AIR_FC_TYPE_BASE(cs[k].type), v.data + v.size);
                            if (!ones) memset(v.data, 0, sizeof v.data);
                            values.push_back(v);
                        }
                    NmAirCompileRequest req = {};
                    req.func_constants = values.data(); req.func_constant_count = uint32_t(values.size());
                    req.metallib_bytes = lib.data(); req.metallib_size = lib.size(); req.function_name = fs[i].name;
                    // as the driver asks (compileFunction in NativeAdrenoMetalV2.mm): half numbers stay small, textures are bindless, argument buffers of tier 2
                    req.flags = NM_AIR_FLAG_ALLOW_FP16 | NM_AIR_FLAG_BINDLESS | NM_AIR_FLAG_TIER2_ARGBUF | (fs[i].stage == NM_AIR_STAGE_FRAGMENT ? NM_AIR_FLAG_FS_DESC_SET_1 : 0u);
                    req.metallib_index = index;
                    if (show) req.flags |= NM_AIR_FLAG_CAPTURE_DISASM;
                    NmAirCompiledShader out = {};
                    const auto t0 = std::chrono::steady_clock::now();
                    const NmAirStatus s = nm_air_compile(c, &req, &out);
                    const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
                    if (s != NM_AIR_OK) dprintf(p[1], "!%d %s\n", (int)s, out.error_detail_utf8 ? out.error_detail_utf8 : "no reason given");
                    else if (ms > 1500) dprintf(p[1], "~%.0f\n", ms);
                    if (show && out.disasm_utf8) fprintf(stderr, "== %s\n%s\n", fs[i].name, out.disasm_utf8);
                    nm_air_shader_free(&out);
                    if (cs) nm_air_metallib_free_function_constants(cs);
                }
                _exit(0);
            }
            close(p[1]);
            FILE *in = fdopen(p[0], "r"); char line[4096]; uint32_t at = next;
            const char *base = strrchr(words[w], '/'); base = base ? base + 1 : words[w];
            while (fgets(line, sizeof line, in)) {
                line[strcspn(line, "\n")] = 0;
                if (line[0] == '@') { at = (uint32_t)atoi(line + 1); ++all; }
                else if (line[0] == '!') { ++bad; ++why[line + 1]; printf("FAILED %s %s: %s\n", base, fs[at].name, line + 1); }
                else if (line[0] == '~') { ++slow; printf("SLOW %s %s: %s ms\n", base, fs[at].name, line + 1); }
            }
            fclose(in);
            int status = 0; waitpid(child, &status, 0);
            if (WIFSIGNALED(status)) {
                char t[64]; snprintf(t, sizeof t, WTERMSIG(status) == SIGALRM ? "takes more than 20 s" : "the compiler CRASHED (signal %d)", WTERMSIG(status));
                ++bad; ++why[t]; printf("FAILED %s %s: %s\n", base, fs[at].name, t);
                next = at + 1;
            } else next = n;
        }
        nm_air_metallib_free_functions(fs);
    }
    printf("== %u functions, %u failed, %u slow\n", all, bad, slow);
    std::multimap<unsigned, std::string, std::greater<unsigned>> order;
    for (auto &x : why) order.insert({x.second, x.first});
    for (auto &x : order) printf("%6u  %s\n", x.first, x.second.c_str());
    return bad != 0;
}
