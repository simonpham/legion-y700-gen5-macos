// SPDX-License-Identifier: BSD-2-Clause-Patent
// The key of a stored shader (patch 0050) on real shader libraries: the same with the library's kept index as without; another function's code changes
// it, as the compiler may put that function into this one; a changed library is not mistaken for the one the index was made from.
//   shader_index LIBRARY...      exit code 0: all right. Run by tools/test-nm.sh.
#include "air_to_nir/air_cache_cabi.h"
#include "mtlb_index.hpp"
#include <chrono>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iterator>
#include <set>

static bool key(const std::vector<uint8_t> &lib, const char *name, const NmAirMtlbIndex *index, std::string &out, bool linked = false) {
    NmAirCompileRequest r{}; NmAirLinkedFunction lf{}; NmAirCacheKey k{};
    static const char kBare[] = "bare code";
    if (linked) {                                               // the library's function called by somebody else's
        lf.symbol_name = name; lf.metallib_bytes = lib.data(); lf.metallib_size = lib.size(); lf.metallib_index = index;
        r.bitcode_bytes = reinterpret_cast<const uint8_t *>(kBare); r.bitcode_size = sizeof(kBare); r.function_name = "main"; r.linked_functions = &lf; r.linked_function_count = 1;
    } else { r.metallib_bytes = lib.data(); r.metallib_size = lib.size(); r.function_name = name; r.metallib_index = index; }
    if (nm_air_cache_compute_key(NM_AIR_CHIP_ADRENO_840, &r, &k) != NM_AIR_OK) return false;
    out = k.hex; return true;
}
#define MUST(c, ...) do { if (!(c)) { std::printf("BAD  %s: ", path); std::printf(__VA_ARGS__); std::printf("\n"); bad++; } } while (0)

int main(int argc, char **argv) {
    int bad = 0; size_t all = 0; double with = 0, without = 0;
    for (int a = 1; a < argc; a++) {
        const char *path = argv[a]; std::ifstream f(path, std::ios::binary);
        std::vector<uint8_t> lib((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
        NmAirMtlbIndex *index = lib.empty() ? nullptr : nm_air_mtlb_index_create(lib.data(), lib.size());
        if (!index) { std::printf("left  %s: no shader library\n", path); continue; }
        std::set<std::string> keys; size_t n = 0;
        for (const auto &fe : index->arc.functions) {
            if (!fe.has_bitcode || n == 200) continue;
            std::string one, two; n++;
            const auto t0 = std::chrono::steady_clock::now(); const bool x = key(lib, fe.name.c_str(), index, one);
            const auto t1 = std::chrono::steady_clock::now(); const bool y = key(lib, fe.name.c_str(), nullptr, two);
            const auto t2 = std::chrono::steady_clock::now();
            with += std::chrono::duration<double, std::milli>(t1 - t0).count(); without += std::chrono::duration<double, std::milli>(t2 - t1).count();
            MUST(x && y, "%s has no key", fe.name.c_str()); MUST(one == two, "%s: another key with the index", fe.name.c_str()); keys.insert(one);
        }
        MUST(keys.size() == n, "%zu functions share %zu keys", n, keys.size()); all += n;
        // The same library with another function's code changed: its own entry in the directory and the code itself.
        const nm::air::MtlbFunctionEntry *first = nullptr, *other = nullptr;
        for (const auto &fe : index->arc.functions) if (fe.has_bitcode && fe.bitcode_size) { if (!first) first = &fe; else if (fe.bitcode_ptr != first->bitcode_ptr) { other = &fe; break; } }
        if (other) {
            std::vector<uint8_t> changed = lib; bool told = false;
            for (size_t i = 0; i + 32 <= changed.size() && !told; i++) if (!std::memcmp(&changed[i], other->sha256, 32)) { changed[i] ^= 1; told = true; }
            changed[size_t(other->bitcode_ptr - lib.data()) + other->bitcode_size / 2] ^= 1;
            for (const bool linked : {false, true}) {
                std::string before, after, stale;
                MUST(key(lib, first->name.c_str(), index, before, linked) && key(changed, first->name.c_str(), nullptr, after, linked), "no key");
                MUST(before != after, "%s: the same key although %s changed (%s)", first->name.c_str(), other->name.c_str(), linked ? "called" : "itself");
                MUST(key(changed, first->name.c_str(), index, stale, linked) && stale == after, "the index of another library was taken (%s)", linked ? "called" : "itself");
            }
        }
        nm_air_mtlb_index_destroy(index);
    }
    std::printf("%s: %zu functions, %.3f ms each with the index, %.3f without\n", bad ? "BAD" : "PASS", all, with / double(all ? all : 1), without / double(all ? all : 1));
    return bad || !all;
}
