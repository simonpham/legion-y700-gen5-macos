// tools/functest: does every function of Metal's standard library give the numbers it gives on Apple's chips?
// functest OUT [fast]: works out each expression below for 4096 inputs (ordinary ones, borders, infinities, no-numbers) on the graphics chip and writes the results to OUT.
//   fast: with fast math, which programs get when they ask for nothing; the borders are not compared then.
// functest show A B TYPE EXPRESSION: every input of one of them with both results.
// functest compare A B [LEAST=16]: reads two such files, lists the expressions whose results differ, for floating point by more than LEAST steps of the last place.
//   clang++ -std=c++20 -O2 -fobjc-arc -framework Metal -framework Foundation functest.mm -o functest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstring>
#include <map>
#include <random>
#include <string>
#include <vector>
namespace {
constexpr uint32_t kInputs = 4096;
struct Case { std::string type, text; };
const char *kPrelude = R"(#include <metal_stdlib>
using namespace metal;
inline uint bits(float x) { return as_type<uint>(x); }
inline uint bits(half x) { return as_type<uint>(float(x)); }
inline uint bits(bfloat x) { return as_type<uint>(float(x)); }
inline uint bits(int x) { return uint(x); }
inline uint bits(uint x) { return x; }
inline uint bits(short x) { return uint(int(x)); }
inline uint bits(ushort x) { return uint(x); }
inline uint bits(char x) { return uint(int(x)); }
inline uint bits(uchar x) { return uint(x); }
inline uint bits(bool x) { return x ? 1u : 0u; }
inline uint bits(long x) { return uint(ulong(x)) ^ uint(ulong(x) >> 32) * 31u; }
inline uint bits(ulong x) { return uint(x) ^ uint(x >> 32) * 31u; }
template <typename T> inline uint bits(vec<T, 2> v) { return bits(v.x) ^ rotate(bits(v.y), 7u); }
template <typename T> inline uint bits(vec<T, 3> v) { return bits(v.x) ^ rotate(bits(v.y), 7u) ^ rotate(bits(v.z), 14u); }
template <typename T> inline uint bits(vec<T, 4> v) { return bits(v.x) ^ rotate(bits(v.y), 7u) ^ rotate(bits(v.z), 14u) ^ rotate(bits(v.w), 21u); }
// how ray tracers and distance searches begin: with nothing hit, infinitely far away
template <typename T> inline int nearest(T a, T b, T c) {
    T v[3] = {a, b, c}, t = T(INFINITY);
    int hit = -1;
    for (int k = 0; k < 3; ++k) { T d = v[k] * v[k] + T(1); if (d < t) { t = d; hit = k; } }
    return t < T(INFINITY) ? hit : -1;
}
)";
// a, b, c: three inputs of the type; A, B: vectors of three made of them; n: a small whole number
const std::vector<const char *> kFloat = {
    "a + b", "a - b", "a * b", "a / b", "-a", "a * b + c", "a < b", "a <= b", "a == b", "a != b", "abs(a)", "acos(a)", "acosh(a)", "asin(a)", "asinh(a)", "atan(a)", "atan2(a, b)", "atanh(a)", "ceil(a)",
    "copysign(a, b)", "cos(a)", "cosh(a)", "cospi(a)", "exp(a)", "exp10(a)", "exp2(a)", "fabs(a)", "fdim(a, b)", "floor(a)", "fma(a, b, c)", "fmax(a, b)", "fmin(a, b)", "fmod(a, b)", "fract(a)",
    "frexp(a, n)", "(frexp(a, n), n)", "ilogb(a)", "ldexp(a, n)", "log(a)", "log10(a)", "log2(a)", "max(a, b)", "min(a, b)", "modf(a, x)", "(modf(a, x), x)", "pow(a, b)", "powr(a, b)", "rint(a)", "round(a)", "rsqrt(a)",
    "sin(a)", "sincos(a, x)", "(sincos(a, x), x)", "sinh(a)", "sinpi(a)", "sqrt(a)", "tan(a)", "tanh(a)", "tanpi(a)", "trunc(a)", "nextafter(a, b)", "max3(a, b, c)", "min3(a, b, c)", "median3(a, b, c)",
    "fmax3(a, b, c)", "fmin3(a, b, c)", "fmedian3(a, b, c)", "clamp(a, T(-1), T(2))", "clamp(a, min(b, c), max(b, c))", "mix(a, b, c)", "saturate(a)", "sign(a)", "smoothstep(T(-1), T(2), a)", "smoothstep(b, c, a)", "step(a, b)",
    "a < T(INFINITY)", "a > T(-INFINITY)", "a == T(INFINITY)", "abs(a) < T(INFINITY)", "a * a < T(INFINITY)", "sqrt(abs(a)) >= T(INFINITY)", "min(a * a, T(INFINITY)) < b", "a * a > T(-INFINITY)", "nearest(a, b, c)",
    "isfinite(a)", "isinf(a)", "isnan(a)", "isnormal(a)", "isordered(a, b)", "isunordered(a, b)", "signbit(a)", "select(a, b, a < c)", "a > 0 ? b : c", "bool(a)", "!a",
    "int(a)", "uint(a)", "short(a)", "ushort(a)", "char(a)", "uchar(a)", "long(a)", "ulong(a)", "float(a)", "half(a)", "int3(A)", "uchar3(A)",
    "dot(A, B)", "length(A)", "length_squared(A)", "distance(A, B)", "distance_squared(A, B)", "normalize(A).x", "normalize(A).z", "cross(A, B).x", "cross(A, B).y", "faceforward(A, B, C).x", "reflect(A, B).y", "refract(A, B, c).z", "max(A, B).y", "A.zyx.x",
    "(T3x3(A, B, C) * A).x", "(A * T3x3(A, B, C)).y", "determinant(T3x3(A, B, C))", "transpose(T3x3(A, B, C))[1].z", "(T3x3(A, B, C) * T3x3(B, C, A))[2].x", "any(isnan(A))", "all(A < B)", "fract(A).y", "floor(A).z", "a * T(0.1)", "T(1) / a", "a - a", "a * T(0)", "(a + b) - b", "abs(a - b) < T(0.001)",
};
const std::vector<const char *> kOnlyFloat = {
    "half(a + b)", "half(a - b)", "half(a * b)", "half(a * b + c)", "half(abs(a) + b)", "half(sqrt(abs(a)))", "half(1.0f / a)", "half(floor(a))", "half(saturate(a))", "half(min(a, b))", "half(-a)", "half(mix(a, b, 0.3f))", "half(dot(A, B))",
    "half(uint(abs(a)) & 0xffffu)", "uchar(a + b)", "uchar(half(a))", "char(half(a))", "uchar(saturate(a) * 255.0f)", "int(half(a))", "uint(half(a) * 255.0h)", "round(a * 0.5f)",
    "as_type<int>(a)", "as_type<float>(as_type<uint>(a) ^ 1u)", "pack_float_to_snorm4x8(float4(a, b, c, a))", "pack_float_to_unorm4x8(float4(a, b, c, a))", "pack_float_to_snorm2x16(float2(a, b))", "pack_float_to_unorm2x16(float2(a, b))",
    "pack_float_to_unorm10a2(float4(a, b, c, a))", "pack_float_to_srgb_unorm4x8(float4(a, b, c, a))", "pack_float_to_unorm565(float3(a, b, c))", "bfloat(a)", "precise::sin(a)", "precise::cos(a)", "precise::tan(a)", "precise::exp(a)", "precise::exp2(a)", "precise::log(a)", "precise::log2(a)", "precise::pow(a, b)", "precise::atan2(a, b)",
    "precise::sqrt(a)", "precise::rsqrt(a)", "precise::divide(a, b)", "precise::fmod(a, b)", "precise::tanh(a)", "fast::sin(a)", "fast::cos(a)", "fast::exp(a)", "fast::log(a)", "fast::pow(a, b)", "fast::normalize(A).x", "fast::length(A)", "fast::clamp(a, b, c)", "fast::max(a, b)", "powr(abs(a), T(2.2))", "pow(abs(a), T(1.0 / 2.4))",
};
const std::vector<const char *> kInt = {
    "a + b", "a - b", "a * b", "b != 0 ? a / b : a", "b != 0 ? a % b : a", "-a", "~a", "a & b", "a | b", "a ^ b", "a << (b & 7)", "a >> (b & 7)", "a << (b & 63)", "a >> (b & 63)", "a < b", "a <= b", "a == b", "!a", "abs(a)", "absdiff(a, b)", "addsat(a, b)", "subsat(a, b)", "clamp(a, min(b, c), max(b, c))", "clz(a)", "ctz(a)", "popcount(a)", "reverse_bits(a)",
    "extract_bits(a, 0u, uint(b) & 7u)", "extract_bits(a, 3u, 5u)", "extract_bits(a, uint(b) & 7u, uint(c) & 7u)", "insert_bits(a, b, 2u, 5u)", "insert_bits(a, b, uint(c) & 7u, 1u + (uint(b) & 7u))", "hadd(a, b)", "rhadd(a, b)", "mad24_(a, b, c)", "mul24_(a, b)", "madhi(a, b, c)", "madsat(a, b, c)", "mulhi(a, b)", "max(a, b)", "min(a, b)", "max3(a, b, c)",
    "min3(a, b, c)", "median3(a, b, c)", "rotate(a, b)", "select(a, b, a < c)", "float(a)", "half(a)", "float(a) / 255.0f", "int(a)", "uint(a)", "short(a)", "ushort(a)", "char(a)", "uchar(a)", "long(a)", "ulong(a)", "bool(a)", "A + B", "A * B", "A.zxy", "max(A, B)", "a == 7 ? b : c", "a / 7", "a % 7", "a / 16", "a % 16", "a * 3 + b", "(a & 15) << 4 | (b & 15)", "ulong(a) * ulong(b)", "long(a) * long(b) >> 5",
};
const std::vector<const char *> kOnlyUint = {
    "as_type<float>(a)", "unpack_snorm4x8_to_float(a).x", "unpack_unorm4x8_to_float(a).y", "unpack_unorm4x8_srgb_to_float(a).z", "unpack_snorm2x16_to_float(a).x", "unpack_unorm2x16_to_float(a).y", "unpack_unorm10a2_to_float(a).z", "unpack_unorm10a2_to_float(a).w",
    "unpack_unorm565_to_float(ushort(a)).y", "unpack_unorm4x8_to_half(a).x", "as_type<half2>(a).x", "as_type<uchar4>(a).z", "as_type<short2>(a).y", "as_type<uint>(uchar4(uchar(a), uchar(b), uchar(c), uchar(a >> 8)))", "unpack_snorm4x8_to_half(a).w",
};

std::vector<Case> cases() {
    std::vector<Case> all;
    for (const char *t : {"float", "half"}) for (auto e : kFloat) all.push_back({t, e});
    for (auto e : kOnlyFloat) all.push_back({"float", e});
    for (const char *t : {"int", "uint", "short", "ushort", "char", "uchar", "long", "ulong"})
        for (auto e : kInt) {
            const std::string x = e, k = t;
            const bool word = k == "int" || k == "uint", wide = k == "long" || k == "ulong";
            if (!word && x.find("24_(") != x.npos) continue;
            if (wide && x == "half(a)") continue;
            all.push_back({t, e});
        }
    for (auto e : kOnlyUint) all.push_back({"uint", e});
    return all;
}

template <typename T> T made(std::mt19937_64 &r, uint32_t i) {
    static const double border[] = {0, -0.0, 1, -1, 0.5, -0.5, 1.5, -1.5, 2.5, 2, -2, 3, 0.1, 1e-3, -1e-3, 1e-7, 3.14159265358979, -3.14159265358979, 1.57079632679, 6.28318530718, 10, 100, -100, 127, 128, 255, 256, 1000, 32767, 32768, 65504, 65535, 1e5, 1e6, -1e6, 1e9,
                                    2147483648.0, 4294967296.0, 1e10, -1e10, 1e15, 1e20, 1e30, 1e38, 1e-20, 1e-30, 1e-38, 1e-42, -1e-42, 0.9999999, 1.0000001, INFINITY, -INFINITY, NAN};
    constexpr uint32_t n = sizeof border / sizeof *border;
    if constexpr (std::is_floating_point_v<T>) {
        if (i < 2048) return T(border[r() % n]);
        const double u = double(r() >> 11) / 9007199254740992.0;
        return i < 3072 ? T(u * 20 - 10) : i < 3584 ? T(u * 2 - 1) : T((r() & 1 ? 1 : -1) * std::exp2(u * 40 - 20));
    } else {
        static const int64_t edge[] = {0, 1, 2, 3, 7, 8, 15, 16, 127, 128, 255, 256, 32767, 32768, 65535, 65536, 0x7fffffff, 0x80000000, 0xffffffff, 0x100000000, INT64_MAX, INT64_MIN, -1, -2, -128, -129, -32768, -32769};
        return i < 1024 ? T(edge[r() % (sizeof edge / sizeof *edge)]) : i < 2048 ? T(r() % 200) : T(r());
    }
}

NSString *source(const std::vector<Case> &some) {
    const std::string t = some[0].type;
    const bool real = t == "float" || t == "half", half = t == "half";
    std::string s = kPrelude;
    s += "typedef " + t + " T;\n";
    if (real) s += "typedef " + t + "3x3 T3x3;\n";
    if (t == "int" || t == "uint") s += "#define mad24_(a, b, c) mad24(a, b, c)\n#define mul24_(a, b) mul24(a, b)\n";
    const std::string in = half ? "float" : t;
    s += "kernel void all_of_them(device const " + in + " *in [[buffer(0)]], device uint *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
         "  const T a = T(in[i * 3]), b = T(in[i * 3 + 1]), c = T(in[i * 3 + 2]); const vec<T, 3> A(a, b, c), B(c, a, b), C(b, c, a); int n = int(i & 15u) - 7; T x; (void)n; (void)x; (void)A; (void)B; (void)C;\n";
    char line[64];
    for (size_t e = 0; e < some.size(); ++e) {
        snprintf(line, sizeof line, "  out[i * %zuu + %zuu] = bits(", some.size(), e);
        s += line + (some[e].text.find("n)") != std::string::npos || some[e].text.find("x)") != std::string::npos ? std::string("[&] { return ") + some[e].text + "; }()" : some[e].text) + ");\n";
    }
    return @((s + "}\n").c_str());
}

// Results of these expressions, one after another for each input; empty for one that the driver refuses alone.
void run(id<MTLDevice> dev, id<MTLCommandQueue> queue, bool fast, const std::vector<Case> &some, size_t from, std::vector<std::vector<uint32_t>> &all) {
    @autoreleasepool {
        NSError *error = nil;
        MTLCompileOptions *o = [MTLCompileOptions new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        o.fastMathEnabled = fast;
#pragma clang diagnostic pop
        id<MTLLibrary> lib = [dev newLibraryWithSource:source(some) options:o error:&error];
        id<MTLComputePipelineState> ready = lib ? [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"all_of_them"] error:&error] : nil;
        if (ready) {
            const std::string t = some[0].type;
            const size_t each = t == "float" || t == "half" || t == "int" || t == "uint" ? 4 : t == "long" || t == "ulong" ? 8 : t == "short" || t == "ushort" ? 2 : 1;
            id<MTLBuffer> in = [dev newBufferWithLength:kInputs * 3 * each options:MTLResourceStorageModeShared], out = [dev newBufferWithLength:kInputs * some.size() * 4 options:MTLResourceStorageModeShared];
            std::mt19937_64 r(7);
            for (uint32_t i = 0; i < kInputs * 3; ++i) {
                if (t == "float" || t == "half") ((float *)in.contents)[i] = made<float>(r, i / 3);
                else if (each == 4) ((uint32_t *)in.contents)[i] = made<uint32_t>(r, i / 3);
                else if (each == 8) ((uint64_t *)in.contents)[i] = made<uint64_t>(r, i / 3);
                else if (each == 2) ((uint16_t *)in.contents)[i] = made<uint16_t>(r, i / 3);
                else ((uint8_t *)in.contents)[i] = made<uint8_t>(r, i / 3);
            }
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:ready]; [enc setBuffer:in offset:0 atIndex:0]; [enc setBuffer:out offset:0 atIndex:1];
            [enc dispatchThreads:MTLSizeMake(kInputs, 1, 1) threadsPerThreadgroup:MTLSizeMake(MIN(64u, ready.maxTotalThreadsPerThreadgroup), 1, 1)];
            [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.status == MTLCommandBufferStatusCompleted) {
                for (size_t e = 0; e < some.size(); ++e) for (uint32_t i = 0; i < kInputs; ++i) all[from + e].push_back(((uint32_t *)out.contents)[i * some.size() + e]);
                return;
            }
            error = cb.error;
        }
        if (some.size() == 1) { printf("refused: %-7s %-50s %s\n", some[0].type.c_str(), some[0].text.c_str(), [error.localizedDescription componentsSeparatedByString:@"\n"].firstObject.UTF8String); return; }
        const size_t half = some.size() / 2;
        run(dev, queue, fast, {some.begin(), some.begin() + half}, from, all);
        run(dev, queue, fast, {some.begin() + half, some.end()}, from + half, all);
    }
}

float real(uint32_t w) { float f; memcpy(&f, &w, 4); return f; }
double steps(uint32_t a, uint32_t b, bool half) { // how many steps of the last place apart
    const float x = real(a), y = real(b);
    if (std::isnan(x) && std::isnan(y)) return 0;
    if (std::isnan(x) != std::isnan(y) || std::isinf(x) != std::isinf(y)) return 1e30;
    if (x == y) return 0;
    const double least = half ? std::exp2(-14) : std::exp2(-126), m = std::max({std::fabs(double(x)), std::fabs(double(y)), least});
    return std::fabs(double(x) - double(y)) / std::exp2(std::floor(std::log2(m)) - (half ? 10 : 23));
}
void inputs(const std::string &t, uint32_t at, float f[3], uint64_t w[3]) { // what input number `at` was
    std::mt19937_64 r(7);
    for (uint32_t i = 0; i <= at * 3 + 2; ++i) {
        if (t == "float" || t == "half") f[i % 3] = made<float>(r, i / 3);
        else w[i % 3] = t == "int" || t == "uint" ? made<uint32_t>(r, i / 3) : t == "long" || t == "ulong" ? made<uint64_t>(r, i / 3) : t == "short" || t == "ushort" ? made<uint16_t>(r, i / 3) : made<uint8_t>(r, i / 3);
    }
}
int compare(const char *one, const char *two, double least, const char *type = nullptr, const char *text = nullptr) {
    NSData *a = [NSData dataWithContentsOfFile:@(one)], *b = [NSData dataWithContentsOfFile:@(two)];
    const std::vector<Case> all = cases();
    const size_t want = all.size() * kInputs * 4 + 8;
    if (a.length != want || b.length != want) { printf("not two results of this program: %zu and %zu bytes, %zu expected\n", a.length, b.length, want); return 2; }
    const uint32_t *x = (const uint32_t *)a.bytes + 2, *y = (const uint32_t *)b.bytes + 2;
    const bool fast = ((const uint32_t *)a.bytes)[1];
    int bad = 0;
    for (size_t e = 0; e < all.size(); ++e, x += kInputs, y += kInputs) {
        const std::string &t = all[e].type, &s = all[e].text;
        if (type) {
            if (t != type || s != text) continue;
            for (uint32_t i = 0; i < kInputs; ++i) {
                float f[3] = {}; uint64_t w[3] = {}; inputs(t, i, f, w);
                printf("%.9g %.9g %.9g | %llx %llx %llx | %.9g %.9g | %x %x\n", f[0], f[1], f[2], w[0], w[1], w[2], real(x[i]), real(y[i]), x[i], y[i]);
            }
            return 0;
        }
        const bool from_real = t == "float" || t == "half";
        auto has = [&](const char *w) { return s.find(w) != s.npos; };
        static const char *whole[] = {"nearest(", "INFINITY)", "int(", "short(", "char(", "long(", "bool(", "as_type<int>", "pack_float", " < ", " <= ", " == ", " != ", "!a", "isfinite", "isinf", "isnan", "isnormal", "isordered", "isunordered", "signbit", "ilogb", ", n), n)", "int3(", "uchar3(", "all(", "any("};
        bool number = from_real;
        for (auto w : whole) if (has(w) && !has("select") && !has("?") && !has("as_type<float>")) number = false;
        if (!from_real) number = s == "float(a)" || s == "half(a)" || has("255.0f") || has("as_type<float>") || (has("unpack_")) || has("as_type<half2>");
        const bool half = (t == "half" && s != "float(a)") || s == "half(a)" || has("to_half") || has("as_type<half2>");
        uint32_t wrong = 0, at = 0; double most = 0;
        for (uint32_t i = fast ? 2048 : 0; i < kInputs; ++i) {
            const double d = number ? steps(x[i], y[i], half) : x[i] == y[i] ? 0 : 1e30;
            if (d > (number ? least : 0)) { ++wrong; if (d > most || wrong == 1) { most = d; at = i; } }
        }
        if (!wrong) continue;
        ++bad;
        float f[3] = {}; uint64_t w[3] = {}; inputs(t, at, f, w);
        char in[160], how[96];
        if (from_real) snprintf(in, sizeof in, "%.9g, %.9g, %.9g", f[0], f[1], f[2]); else snprintf(in, sizeof in, "%llx, %llx, %llx", w[0], w[1], w[2]);
        if (number) snprintf(how, sizeof how, "%.9g and %.9g", real(x[at]), real(y[at])); else snprintf(how, sizeof how, "%x and %x", x[at], y[at]);
        printf("%-7s %-52s %4u of %u differ, most %-9.3g at (%s): %s\n", t.c_str(), s.c_str(), wrong, fast ? kInputs - 2048 : kInputs, most >= 1e30 ? INFINITY : most, in, how);
    }
    printf("%d of %zu expressions differ\n", bad, all.size());
    return bad != 0;
}
} // namespace

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 5 && !strcmp(argv[1], "show")) return compare(argv[2], argv[3], 0, argv[4], argv[5]);
        if (argc > 3 && !strcmp(argv[1], "compare")) return compare(argv[2], argv[3], argc > 4 ? atof(argv[4]) : 16);
        if (argc < 2) return 2;
        const bool fast = argc > 2 && !strcmp(argv[2], "fast");
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue];
        const std::vector<Case> all = cases();
        std::vector<std::vector<uint32_t>> results(all.size());
        for (size_t i = 0; i < all.size();) { // forty expressions of one type in a program
            size_t j = i;
            while (j < all.size() && j < i + 40 && all[j].type == all[i].type) ++j;
            run(dev, queue, fast, {all.begin() + i, all.begin() + j}, i, results);
            i = j;
        }
        NSMutableData *file = [NSMutableData data];
        const uint32_t head[2] = {0x66756e63, fast};
        [file appendBytes:head length:8];
        size_t refused = 0;
        for (auto &r : results) { if (r.empty()) { ++refused; r.assign(kInputs, 0xdeadbeef); } [file appendBytes:r.data() length:kInputs * 4]; }
        [file writeToFile:@(argv[1]) atomically:NO];
        printf("%s: %zu expressions%s, %zu refused\n", dev.name.UTF8String, all.size(), fast ? " with fast math" : "", refused);
        return 0;
    }
}
