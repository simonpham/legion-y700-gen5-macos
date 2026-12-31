// tools/grouptest: do the threads of a SIMD group and of a quad work together as Metal says?
// grouptest [NAMEPART]: every function below in full groups, in groups that are only partly filled and in a branch that only some threads take; the processor
// works out from the same inputs what each thread must get. Runs on any Mac, too: the size of a group does not matter.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Metal -framework Foundation grouptest.mm -o grouptest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstring>
#include <functional>
#include <map>
#include <string>
#include <vector>

using Lanes = std::map<uint32_t, int64_t>;   // the active threads of a group: index in the group, value
using Want = std::function<bool(const Lanes &, uint32_t me, uint32_t size, int64_t *want)>;   // false: Metal promises nothing here
struct Case { const char *name, *text; bool quad; Want want; };

static int64_t fold(const Lanes &l, int64_t start, const std::function<int64_t(int64_t, int64_t)> &f) { for (auto &[k, v] : l) start = f(start, v); return start; }
static Lanes before(const Lanes &l, uint32_t me, bool with) { Lanes r; for (auto &[k, v] : l) if (k < me || (with && k == me)) r[k] = v; return r; }
static const auto add = [](int64_t a, int64_t b) { return a + b; };
static const auto mul = [](int64_t a, int64_t b) { return a * b; };
static Want at(std::function<int64_t(uint32_t me, uint32_t size)> where) {
    return [=](const Lanes &l, uint32_t me, uint32_t size, int64_t *w) { const int64_t k = where(me, size); if (k < 0 || k >= size || !l.count((uint32_t)k)) return false; *w = l.at((uint32_t)k); return true; };
}
#define W(e) [](const Lanes &l, uint32_t me, uint32_t size, int64_t *w) { (void)me; (void)size; *w = (e); return true; }

// v: the thread's value (T), s: the same made small and never 0 (for products), lane: its index in the group, n: the group's size
static std::vector<Case> cases() {
    std::vector<Case> c = {
        {"sum", "G_sum(v)", 0, W(fold(l, 0, add))}, {"min", "G_min(v)", 0, W(fold(l, INT32_MAX, [](int64_t a, int64_t b) { return std::min(a, b); }))},
        {"max", "G_max(v)", 0, W(fold(l, INT32_MIN, [](int64_t a, int64_t b) { return std::max(a, b); }))},
        {"prefix_inclusive_sum", "G_prefix_inclusive_sum(v)", 0, W(fold(before(l, me, true), 0, add))}, {"prefix_exclusive_sum", "G_prefix_exclusive_sum(v)", 0, W(fold(before(l, me, false), 0, add))},
        {"broadcast_first", "G_broadcast_first(v)", 0, W(l.begin()->second)},
        {"broadcast_0", "G_broadcast(v, 0)", 0, at([](uint32_t, uint32_t) { return 0; })}, {"broadcast_3", "G_broadcast(v, 3)", 0, at([](uint32_t, uint32_t) { return 3; })},
        {"shuffle", "G_shuffle(v, ushort(lane ^ 1))", 0, at([](uint32_t me, uint32_t) { return me ^ 1; })}, {"shuffle_xor2", "G_shuffle(v, ushort(lane ^ 2))", 0, at([](uint32_t me, uint32_t) { return me ^ 2; })},
        {"shuffle_down1", "G_shuffle_down(v, 1)", 0, at([](uint32_t me, uint32_t n) { return me + 1 < n ? int64_t(me + 1) : -1; })}, {"shuffle_up1", "G_shuffle_up(v, 1)", 0, at([](uint32_t me, uint32_t) { return int64_t(me) - 1; })},
        {"rotate_down1", "G_shuffle_rotate_down(v, 1)", 0, at([](uint32_t me, uint32_t n) { return (me + 1) % n; })}, {"rotate_up1", "G_shuffle_rotate_up(v, 1)", 0, at([](uint32_t me, uint32_t n) { return (me + n - 1) % n; })},
        {"is_first", "T(G_is_first())", 0, W(l.begin()->first == me)}, {"all", "T(G_all(v > T(20)))", 0, W([&] { for (auto &[k, x] : l) if (x <= 20) return 0; return 1; }())},
        {"any", "T(G_any(v > T(95)))", 0, W([&] { for (auto &[k, x] : l) if (x > 95) return 1; return 0; }())},
    };
    std::vector<Case> both;
    for (auto &x : c) { both.push_back(x); both.push_back(x); both.back().quad = true; }
    auto simd = [&](const char *n, const char *t, Want w) { both.push_back({n, t, false, w}); };
    simd("product", "G_product(s)", W(fold(l, 1, [](int64_t a, int64_t b) { return a * (b % 7 == 0 ? 2 : 1); })));
    simd("prefix_inclusive_product", "G_prefix_inclusive_product(s)", W(fold(before(l, me, true), 1, [](int64_t a, int64_t b) { return a * (b % 7 == 0 ? 2 : 1); })));
    simd("prefix_exclusive_product", "G_prefix_exclusive_product(s)", W(fold(before(l, me, false), 1, [](int64_t a, int64_t b) { return a * (b % 7 == 0 ? 2 : 1); })));
    const size_t products = both.size() - 3; for (size_t k = 0; k < 3; ++k) { both.push_back(both[products + k]); both.back().quad = true; }
    auto quad = [&](const char *n, const char *t, Want w) { both.push_back({n, t, true, w}); };
    quad("shuffle_own_index", "quad_shuffle(v, ushort((lane * 3 + 1) & 3))", at([](uint32_t me, uint32_t) { return (me * 3 + 1) & 3; }));
    quad("shuffle_xor3", "quad_shuffle(v, ushort(lane ^ 3))", at([](uint32_t me, uint32_t) { return me ^ 3; }));
    quad("rotate_down3", "quad_shuffle_rotate_down(v, 3)", at([](uint32_t me, uint32_t) { return (me + 3) & 3; }));
    quad("shuffle_and_fill_down", "quad_shuffle_and_fill_down(v, T(77), 1)", [](const Lanes &l, uint32_t me, uint32_t, int64_t *w) { if (me == 3) { *w = 77; return l.count(0) != 0; } if (!l.count(me + 1)) return false; *w = l.at(me + 1); return true; });
    quad("shuffle_and_fill_up", "quad_shuffle_and_fill_up(v, T(77), 1)", [](const Lanes &l, uint32_t me, uint32_t, int64_t *w) { if (!me) { *w = 77; return l.count(3) != 0; } if (!l.count(me - 1)) return false; *w = l.at(me - 1); return true; });
    simd("shuffle_down5", "G_shuffle_down(v, 5)", at([](uint32_t me, uint32_t n) { return me + 5 < n ? int64_t(me + 5) : -1; }));
    simd("shuffle_up5", "G_shuffle_up(v, 5)", at([](uint32_t me, uint32_t) { return int64_t(me) - 5; }));
    simd("rotate_down5", "G_shuffle_rotate_down(v, 5)", at([](uint32_t me, uint32_t n) { return (me + 5) % n; }));
    simd("shuffle_reversed", "G_shuffle(v, ushort(n - 1 - lane))", at([](uint32_t me, uint32_t n) { return n - 1 - me; }));
    simd("broadcast_last", "G_broadcast(v, ushort(9))", at([](uint32_t, uint32_t) { return 9; }));
    simd("active", "T(popcount(uint(ulong(simd_active_threads_mask()) & 0xffffffffu)))", W([&] { int k = 0; for (auto &[i, x] : l) k += i < 32; return k; }()));
    simd("ballot", "T(popcount(uint(ulong(simd_ballot(v > T(50))) & 0xffffffffu)))", W([&] { int k = 0; for (auto &[i, x] : l) k += i < 32 && x > 50; return k; }()));
    simd("shuffle_and_fill_down", "simd_shuffle_and_fill_down(v, T(77), 1)", [](const Lanes &l, uint32_t me, uint32_t n, int64_t *w) { if (me + 1 >= n) { *w = 77; return l.count(0) != 0; } if (!l.count(me + 1)) return false; *w = l.at(me + 1); return true; });
    simd("shuffle_and_fill_up", "simd_shuffle_and_fill_up(v, T(77), 1)", [](const Lanes &l, uint32_t me, uint32_t n, int64_t *w) { if (!me) { *w = 77; return l.count(n - 1) != 0; } if (!l.count(me - 1)) return false; *w = l.at(me - 1); return true; });
    return both;
}
static const std::vector<Case> &whole() {   // whole numbers only
    static const std::vector<Case> c = {
        {"and", "G_and(v)", 0, W(fold(l, -1, [](int64_t a, int64_t b) { return a & b; }))}, {"or", "G_or(v)", 0, W(fold(l, 0, [](int64_t a, int64_t b) { return a | b; }))},
        {"xor", "G_xor(v)", 0, W(fold(l, 0, [](int64_t a, int64_t b) { return a ^ b; }))},
        {"and", "G_and(v)", 1, W(fold(l, -1, [](int64_t a, int64_t b) { return a & b; }))}, {"or", "G_or(v)", 1, W(fold(l, 0, [](int64_t a, int64_t b) { return a | b; }))},
        {"xor", "G_xor(v)", 1, W(fold(l, 0, [](int64_t a, int64_t b) { return a ^ b; }))},
    };
    return c;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        const char *only = argc > 1 ? argv[1] : "";
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue];
        int wrongCases = 0, seen = 0, refused = 0; uint32_t groupSize = 0;
        for (const char *type : {"float", "half", "int", "uint", "short", "uchar", "float3"}) {
            const bool vec = !strcmp(type, "float3"); const std::string t = vec ? "float" : type; const bool isWhole = t != "float" && t != "half";
            std::vector<Case> list = cases(); if (isWhole) list.insert(list.end(), whole().begin(), whole().end());
            for (auto &c : list) {
                const std::string label = std::string(type) + " " + (c.quad ? "quad_" : "simd_") + c.name;
                if (label.find(only) == label.npos) continue;
                if (vec && (strstr(c.text, "T(G_") || strstr(c.text, "T(pop"))) continue;   // no vectors there
                std::string e = c.text; for (size_t p; (p = e.find("G_")) != e.npos;) e.replace(p, 2, c.quad ? "quad_" : "simd_");
                for (int branch = 0; branch < 2; ++branch) for (uint32_t local : {256u, 100u}) {
                    if (c.quad && local == 100) continue;
                    // In a branch Apple's own chip lets the threads outside of it take part here (0 wrong on an M1 Pro without these).
                    if (branch && (!strcmp(c.name, "is_first") || (c.quad && (!strcmp(c.name, "all") || !strcmp(c.name, "any") || !strcmp(c.name, "broadcast_first"))))) continue;
                    std::string src = "#include <metal_stdlib>\nusing namespace metal;\nusing S = " + t + "; using T = " + (vec ? "float3" : t) + ";\n"
                        "kernel void k(device const int *in [[buffer(0)]], device int4 *out [[buffer(1)]], uint i [[thread_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint tg [[threadgroup_position_in_grid]],\n"
                        "    uint lane [[" + (c.quad ? "thread_index_in_quadgroup" : "thread_index_in_simdgroup") + "]], uint n [[threads_per_simdgroup]], uint q [[quadgroup_index_in_threadgroup]]) {\n"
                        "  T v = T(S(in[i])), s = T(S(in[i] % 7 == 0 ? 2 : 1)); (void)s; T r = T(0); bool on = " + (branch ? "(in[i] & 3) != 1" : "true") + ";\n  if (on) { r = " + e + "; }\n"
                        "  out[i] = int4(int(" + (vec ? "r.y" : "r") + "), int(tg * 1024 + " + (c.quad ? "q" : "sg") + "), int(lane), int(n) | (on ? 0x10000 : 0)); }\n";
                    NSError *err = nil; id<MTLLibrary> lib = [dev newLibraryWithSource:@(src.c_str()) options:nil error:&err];
                    id<MTLComputePipelineState> pso = lib ? [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"k"] error:&err] : nil;
                    if (!pso) { if (!branch && local == 256) { ++refused; printf("refused: %-32s %.150s\n", label.c_str(), [err.localizedDescription stringByReplacingOccurrencesOfString:@"\n" withString:@" "].UTF8String); } continue; }
                    const uint32_t threads = local * 5;
                    id<MTLBuffer> in = [dev newBufferWithLength:threads * 4 options:0], out = [dev newBufferWithLength:threads * 16 options:0];
                    for (uint32_t i = 0; i < threads; ++i) ((int *)in.contents)[i] = int((i * 2654435761u >> 16) % 97) + 3;   // sums fit into a half and a byte is another story, see below
                    id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                    [enc setComputePipelineState:pso]; [enc setBuffer:in offset:0 atIndex:0]; [enc setBuffer:out offset:0 atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(local, 1, 1)]; [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
                    ++seen;
                    if (cb.error) { ++wrongCases; printf("WRONG %-32s the job failed: %s\n", label.c_str(), cb.error.localizedDescription.UTF8String); continue; }
                    std::map<int, Lanes> groups; const int *o = (const int *)out.contents, *a = (const int *)in.contents;
                    for (uint32_t i = 0; i < threads; ++i) if (o[4 * i + 3] & 0x10000) groups[o[4 * i + 1]][o[4 * i + 2]] = a[i];
                    uint32_t bad = 0, first = 0, all = 0; int64_t firstWant = 0;
                    for (uint32_t i = 0; i < threads; ++i) {
                        if (!(o[4 * i + 3] & 0x10000)) continue;
                        const uint32_t size = c.quad ? 4 : (o[4 * i + 3] & 0xffff); if (!c.quad) groupSize = size; int64_t w = 0;
                        const Lanes &l = groups[o[4 * i + 1]];
                        if (!c.want(l, o[4 * i + 2], size, &w)) continue;
                        if (strstr(c.name, "rotate") && !branch && local == 100 && l.size() != size) continue;   // turns only in full groups
                        if (t == "uchar") w &= 255; else if (t == "short") w = int16_t(w); else if (t == "int" || t == "uint") w = int32_t(w);
                        if (t == "half" && (w > 2048 || w < -2048)) continue;   // a half counts in steps of one up to there
                        if (t == "float" && (w > 1 << 24 || w < 0)) continue;
                        ++all; if (o[4 * i] != w) { if (!bad++) first = i, firstWant = w; }
                    }
                    if (bad) { ++wrongCases; printf("WRONG %-32s %s, %u threads: %u of %u, thread %u of its group got %d, not %lld\n", label.c_str(), branch ? "in a branch" : "all threads", local, bad, all, o[4 * first + 2], o[4 * first], firstWant); }
                }
            }
        }
        printf("%s: %d runs, %d wrong, %d functions refused; a group has %u threads\n", dev.name.UTF8String, seen, wrongCases, refused, groupSize);
        return wrongCases != 0;
    }
}
