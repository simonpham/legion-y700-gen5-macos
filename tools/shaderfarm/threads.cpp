// tools/shaderfarm/threads: the same shader must become the same machine code every time, also when others are compiled at the same moment. A game compiles on all cores at once;
// if the result depends on that, two shaders that promise the same position ([[position, invariant]]) come apart by the last bit, and black holes appear (BACKLOG 184).
// Compiles each function of each library alone, then ROUNDS times on 8 threads in changing order. threads ROUNDS FILE.metallib...
#include "air_to_nir/air_to_nir_cabi.h"
#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <random>
#include <string>
#include <thread>
#include <vector>
struct Job { const std::vector<uint8_t> *lib; const char *file; std::string name; uint32_t stage; std::vector<NmAirFuncConstValue> values; std::string alone; std::atomic<unsigned> other{0}; };
static std::string compiled(NmAirCompiler *c, const Job &j)
{
    NmAirCompileRequest q = {}; q.func_constants = j.values.data(); q.func_constant_count = uint32_t(j.values.size()); q.metallib_bytes = j.lib->data(); q.metallib_size = j.lib->size(); q.function_name = j.name.c_str();
    q.flags = NM_AIR_FLAG_ALLOW_FP16 | NM_AIR_FLAG_BINDLESS | NM_AIR_FLAG_TIER2_ARGBUF | (j.stage == NM_AIR_STAGE_FRAGMENT ? NM_AIR_FLAG_FS_DESC_SET_1 : 0u);
    NmAirCompiledShader o = {}; const NmAirStatus s = nm_air_compile(c, &q, &o); std::string r = s == NM_AIR_OK ? std::string((const char *)o.ir3_bytes, o.ir3_byte_count) : "failed"; nm_air_shader_free(&o); return r;
}
int main(int n, char **v)
{
    if (n < 3) return 2;
    const int rounds = atoi(v[1]); std::vector<Job *> jobs;
    for (int i = 2; i < n; ++i) {
        std::ifstream in(v[i], std::ios::binary); auto *lib = new std::vector<uint8_t>((std::istreambuf_iterator<char>(in)), {}); NmAirFunctionDesc *f = nullptr; uint32_t k = 0;
        if (lib->empty() || nm_air_metallib_list_functions(lib->data(), lib->size(), 0, &f, &k) != NM_AIR_OK) { printf("unreadable: %s\n", v[i]); return 2; }
        NmAirMtlbIndex *ix = nm_air_mtlb_index_create(lib->data(), lib->size()); const char *base = strrchr(v[i], '/');
        for (uint32_t a = 0; a < k; ++a) {
            if (f[a].stage != NM_AIR_STAGE_VERTEX && f[a].stage != NM_AIR_STAGE_FRAGMENT && f[a].stage != NM_AIR_STAGE_COMPUTE) continue;
            auto *j = new Job; j->lib = lib; j->file = base ? base + 1 : v[i]; j->name = f[a].name; j->stage = f[a].stage; NmAirFuncConstInfo *cs = nullptr; uint32_t cn = 0;
            if (nm_air_mtlb_index_list_function_constants(ix, f[a].name, &cs, &cn) == NM_AIR_OK) for (uint32_t b = 0; b < cn; ++b) {
                NmAirFuncConstValue x = {}; x.index = cs[b].index; x.type = cs[b].type; const uint32_t p = std::max<uint32_t>(1, NM_AIR_FC_TYPE_COMPONENTS(x.type)); x.size = std::min<uint32_t>(p * 4, sizeof x.data); j->values.push_back(x); }
            jobs.push_back(j);
        }
    }
    NmAirCompiler *c = nullptr; if (nm_air_compiler_create(0x44050a31u, &c) != NM_AIR_OK) return 3;
    for (Job *j : jobs) j->alone = compiled(c, *j);
    unsigned again = 0, failed = 0; for (Job *j : jobs) { again += compiled(c, *j) != j->alone; failed += j->alone == "failed"; }
    std::vector<size_t> order; std::mt19937 rnd(7); for (int r = 0; r < rounds; ++r) { const size_t at = order.size(); for (size_t i = 0; i < jobs.size(); ++i) order.push_back(i); std::shuffle(order.begin() + at, order.end(), rnd); }
    std::atomic<size_t> next{0}; std::vector<std::thread> t;
    for (int k = 0; k < 8; ++k) t.emplace_back([&] { NmAirCompiler *m = nullptr; if (nm_air_compiler_create(0x44050a31u, &m) != NM_AIR_OK) return; for (size_t i; (i = next++) < order.size();) { Job &j = *jobs[order[i]]; if (compiled(m, j) != j.alone) ++j.other; } });
    for (auto &x : t) x.join();
    unsigned bad = 0, times = 0; for (Job *j : jobs) if (j->other) { ++bad; times += j->other; if (bad <= 10) printf("%s %s: %u of %d times another machine code\n", j->file, j->name.c_str(), j->other.load(), rounds); }
    printf("%zu shaders (%u refused), %u differ alone, %u differ beside others (%u of %zu compiles)\n", jobs.size(), failed, again, bad, times, order.size());
    return bad || again;
}
