// tools/foldtest: does our Metal compiler calculate as Apple's graphics chip does? On the Mac, without the tablet.
// foldtest [PROGRAMS=200] [FIRST=1] [STATEMENTS=24]: makes up kernels of integer arithmetic whose only inputs are function constants. Apple's front end
// makes the library (with LLVM's own tricks: i2, i33, funnel shifts, switches turned into tables), this Mac's graphics chip runs it, and our compiler gets the
// same library with the same constants: all that is left for it is a list of stored numbers. Both must be equal. SHOW=1 prints the programs that differ, SHRINK=1 only the lines that it takes.
// foldtest each: every arithmetic function that Metal has, one kernel each and for every type it takes; those of real numbers may differ a little.
// build.sh builds it against the driver's compiler and Mesa for the Mac.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "air_to_nir/air_to_nir_cabi.h"
#include <cmath>
#include <map>
#include <random>
#include <sstream>
#include <string>
#include <vector>
@interface NSObject (MetalKeeps) - (BOOL)serializeToURL:(NSURL *)url error:(NSError **)error; @end
namespace {
constexpr uint32_t kIn = 6, kOut = 12;
std::mt19937 rnd; uint32_t any(uint32_t n) { return rnd() % n; }
std::string v() { return "v" + std::to_string(any(kOut)); }
std::string num() { static const char *odd[] = {"0u", "1u", "3u", "7u", "0xffu", "0x80u", "0x7fffu", "0x8000u", "0xffffu", "0x7fffffffu", "0x80000000u", "0xffffffffu"}; return any(3) ? std::to_string(rnd()) + "u" : odd[any(12)]; }
std::string operand() { return any(4) ? v() : num(); }
const char *kTypes[] = {"char", "uchar", "short", "ushort", "int", "uint", "long", "ulong"}; const uint32_t kBits[] = {8, 8, 16, 16, 32, 32, 64, 64};
// Not here, because the M1 Pro itself gets them wrong (checked by hand calculation): dividing by what comes out of reverse_bits (x % 1 gives -15), and rotate of
// 8 or 16 bits by a number that isn't constant. `each` has both alone.
// One statement: `v = ...`. {t} is a random type, {b} a number below its width, {s} a small shift, {x} {y} {z} operands.
const char *kForms[] = {
    "uint({t}({x}) + {t}({y}))", "uint({t}({x}) - {t}({y}))", "uint({t}({x}) * {t}({y}))", "uint({t}({x}) / {t}(({y} & 0x3fu) | 1u))", "uint({t}({x}) % {t}(({y} & 0x3fu) | 1u))",
    "uint({t}({t}({x}) << {b}))", "uint({t}({x}) >> {b})", "uint({t}({x}) < {t}({y}) ? {z} : {x} ^ {y})", "uint({t}({x}) == {t}({y}))", "uint(min({t}({x}), {t}({y})))", "uint(max({t}({x}), {t}({y})))",
    "uint(clamp(int({x}), -int({y} & 0xffffu), int({z} & 0xffffu)))", "uint(abs(int({x})))", "uint(absdiff({n}({x}), {n}({y})))", "uint({n}(mulhi({n}({x}), {n}({y}))))",
    "uint({n}(madhi({n}({x}), {n}({y}), {n}({z}))))", "uint(rotate({m}({x}), {m}({y})))", "uint(popcount({n}({x})))", "uint(clz({n}({x})))", "uint(ctz({n}({x})))",
    "uint(extract_bits({m}({x}), {s}, {w}))", "uint(insert_bits({m}({x}), {m}({y}), {s}, {w}))", "uint({n}(hadd({n}({x}), {n}({y}))))", "uint({n}(rhadd({n}({x}), {n}({y}))))", "uint({n}(addsat({n}({x}), {n}({y}))))",
    "uint({n}(subsat({n}({x}), {n}({y}))))", "select({x}, {y}, bool({z} & 1u))", "as_type<uint>(uchar4(as_type<uchar4>({x})).{q})", "as_type<uint>(as_type<uchar4>({x}) + as_type<uchar4>({y}))",
    "as_type<uint>(as_type<short2>({x}) * as_type<short2>({y}))", "as_type<uint>(max(as_type<char4>({x}), as_type<char4>({y})))", "uint((ulong({x}) * ulong({y})) >> {s})", "uint((long(int({x})) * long(int({y}))) >> 33)",
    "as_type<uint2>(ulong({x}) * ulong({y}) + ulong({z}))[{y} & 1u]", "uint4({x}, {y}, {z}, {x} + 1u)[{z} & 3u]", "uint(all(uint2({x}, {y}) > uint2({y}, {z}))) + uint(any(int2({x}, {y}) < int2({y}, {z})))", "uint(int({x}) >> 31) ^ (({y} << 7) | ({y} >> 25))",
    "uint(int({x} << 27) >> 27)", "uint(int({x} << 19) >> 24)", "({x} & 3u) * ({y} & 7u) + ({z} >> 30)", "uint(char({x} & 0x1fu) - char({y} & 0x3fu))",
};
std::string replace(std::string s, const std::string &a, const std::function<std::string()> &b) { for (size_t p; (p = s.find(a)) != std::string::npos;) s.replace(p, a.size(), b()); return s; }
std::string form() {
    std::string s = kForms[any(sizeof kForms / sizeof *kForms)]; const uint32_t t = any(8), n = any(6), w = 1 + any(12); static const char *q[] = {"wzyx", "yxwz", "xxyy", "zwxy"};
    s = replace(s, "{t}", [&] { return kTypes[t]; }); s = replace(s, "{b}", [&] { return std::to_string(any(kBits[t])); }); s = replace(s, "{n}", [&] { return kTypes[n]; }); s = replace(s, "{m}", [&] { return kTypes[4 + n % 2]; });
    s = replace(s, "{s}", [&] { return std::to_string(any(20)) + "u"; }); s = replace(s, "{w}", [&] { return std::to_string(w) + "u"; }); s = replace(s, "{q}", [&] { return q[any(4)]; });
    const std::string x = operand(), y = operand(), z = operand(); s = replace(s, "{x}", [&] { return x; }); s = replace(s, "{y}", [&] { return y; }); return replace(s, "{z}", [&] { return z; });
}
std::string source(int statements) {
    std::string o = "#include <metal_stdlib>\nusing namespace metal;\n"; for (uint32_t i = 0; i < kIn; ++i) o += "constant uint c" + std::to_string(i) + " [[function_constant(" + std::to_string(i) + ")]];\n";
    o += "kernel void go(device uint *out [[buffer(0)]]) {\nuint "; for (uint32_t i = 0; i < kOut; ++i) o += (i ? ", v" : "v") + std::to_string(i) + " = c" + std::to_string(i % kIn) + (i < kIn ? "" : " * " + std::to_string(i * 7919u) + "u"); o += ";\n";
    for (int i = 0; i < statements; ++i) { const uint32_t r = any(20); const std::string a = v(), b = v(), c = v(), n = std::to_string(i);
        if (r == 0) o += "for (uint i" + n + " = 0, n = 1 + " + b + " % " + std::to_string(2 + any(9)) + "; i" + n + " < n; ++i" + n + ") " + a + " += i" + n + (any(2) ? "" : " * " + std::to_string(1 + any(9))) + ";\n"; // LLVM knows a formula for it
        else if (r == 1) { const uint32_t k = 2 + any(9); o += "switch (" + b + " % " + std::to_string(k) + ") {"; for (uint32_t j = 0; j + 1 < k; ++j) o += " case " + std::to_string(j) + ": " + a + " = " + (any(3) ? num() : c) + "; break;"; o += " default: " + a + " ^= " + num() + "; }\n"; }
        else if (r == 2) o += "switch ((" + b + " >> " + std::to_string(any(29)) + ") & 7u) { case 0: " + a + " += " + c + "; break; case 3: " + a + " = " + form() + "; break; case 4: case 7: " + a + " ^= " + num() + "; break; case 6: " + a + " = ~" + c + "; }\n";
        else if (r == 3) o += "if (int(" + b + ") " + (any(2) ? "<" : ">=") + " int(" + c + ")) " + a + " = " + form() + ";\n";
        else o += a + " = " + form() + ";\n"; }
    for (uint32_t i = 0; i < kOut; ++i) o += "out[" + std::to_string(i) + "] = v" + std::to_string(i) + ";\n"; return o + "}\n";
}
// The numbers in `@store_ssbo (%value, %buffer, %offset)`; false when one is not known.
bool stored(const std::string &nir, uint32_t *out) {
    std::map<std::string, std::vector<uint64_t>> known; std::istringstream in(nir); std::string l; uint32_t have = 0;
    while (std::getline(in, l)) {
        const size_t c = l.find("= load_const (");
        if (c != std::string::npos) { const size_t p = l.find('%'); std::string n = l.substr(p, l.find(' ', p) - p); std::vector<uint64_t> &w = known[n]; for (size_t q = c + 14; q < l.size();) { w.push_back(strtoull(l.c_str() + q, nullptr, 0)); const size_t e = l.find_first_of(",)", q); if (e == std::string::npos || l[e] == ')') break; q = l.find("0x", e); } continue; }
        const size_t s = l.find("@store_ssbo ("); if (s == std::string::npos) continue;
        std::vector<std::string> a; for (size_t q = s + 13; a.size() < 3;) { const size_t e = l.find_first_of(" ,)", q); a.push_back(l.substr(q, e - q)); q = l.find('%', e); if (q == std::string::npos) break; }
        if (a.size() < 3 || !known.count(a[0]) || !known.count(a[2])) return false;
        const size_t m = l.find("wrmask="); uint32_t i = 0; for (size_t q = m + 7; q < l.size() && strchr("xyzwabcdefghijklmnop", l[q]); ++q, ++i) {} // consecutive from x on
        const uint32_t at = known[a[2]][0] / 4; for (uint32_t k = 0; k < i && k < known[a[0]].size(); ++k) if (at + k < kOut) { out[at + k] = known[a[0]][k]; ++have; }
    }
    return have == kOut;
}
struct Answer { enum How { Same, Differs, Refused, Open, NoSource } how = Same; std::string text; uint32_t got[kOut] = {}, want[kOut] = {}; };
struct Pair { // the same library on this Mac's graphics chip and through our compiler
    id<MTLDevice> dev; id<MTLCommandQueue> q; id<MTLBuffer> out; NmAirCompiler *cc; NSURL *file;
    Answer ask(const std::string &src, const uint32_t *in) { @autoreleasepool {
        Answer a; NSError *e = nil; const auto no = [&] { a.how = Answer::NoSource; a.text = e.localizedDescription.UTF8String ?: "no answer"; return a; };
        id<MTLLibrary> lib = [dev newLibraryWithSource:@(src.c_str()) options:nil error:&e]; if (!lib || ![(NSObject *)lib serializeToURL:file error:&e]) return no(); NSData *d = [NSData dataWithContentsOfURL:file];
        MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new]; NmAirFuncConstValue vals[kIn] = {}; for (uint32_t i = 0; i < kIn; ++i) { [fc setConstantValue:in + i type:MTLDataTypeUInt atIndex:i]; vals[i].index = i; vals[i].type = NM_AIR_FC_UINT32; vals[i].size = 4; memcpy(vals[i].data, in + i, 4); }
        id<MTLFunction> f = [lib newFunctionWithName:@"go" constantValues:fc error:&e]; id<MTLComputePipelineState> ps = f ? [dev newComputePipelineStateWithFunction:f error:&e] : nil; if (!ps) return no();
        memset(out.contents, 0, out.length); id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:ps]; [c setBuffer:out offset:0 atIndex:0]; [c dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted];
        memcpy(a.want, out.contents, sizeof a.want); NmAirCompileRequest r{}; r.metallib_bytes = (const uint8_t *)d.bytes; r.metallib_size = d.length; r.function_name = "go"; r.func_constants = vals; r.func_constant_count = kIn; r.flags = NM_AIR_FLAG_ALLOW_FP16 | NM_AIR_FLAG_BINDLESS | NM_AIR_FLAG_TIER2_ARGBUF | NM_AIR_FLAG_CAPTURE_NIR; NmAirCompiledShader o{};
        if (nm_air_compile(cc, &r, &o)) { a.how = Answer::Refused; a.text = o.error_detail_utf8 ?: ""; return a; }
        a.how = !stored(o.nir_utf8, a.got) ? Answer::Open : memcmp(a.got, a.want, sizeof a.got) ? Answer::Differs : Answer::Same; if (a.how == Answer::Open && getenv("SHOW")) a.text = o.nir_utf8; nm_air_shader_free(&o); return a; } }
};
// Every function of metal_integer, metal_math, metal_common, metal_relational and metal_pack that calculates. T is the type, a b c its arguments.
int each(Pair &p) {
    struct F { const char *text, *types; }; static const F fs[] = {
        {"abs(a)", "i"}, {"absdiff(a, b)", "i"}, {"addsat(a, b)", "i"}, {"clamp(a, min(b, c), max(b, c))", "if"}, {"clz(a)", "i"}, {"ctz(a)", "i"}, {"extract_bits(a, 3u, 4u)", "i"}, {"insert_bits(a, b, 2u, 5u)", "i"}, {"hadd(a, b)", "i"}, {"mad24(a >> 8, b >> 8, c)", "w"}, {"mul24(a >> 8, b >> 8)", "w"},
        {"madhi(a, b, c)", "i"}, {"madsat(a, b, c)", "i"}, {"max(a, b)", "if"}, {"max3(a, b, c)", "if"}, {"median3(a, b, c)", "if"}, {"min(a, b)", "if"}, {"min3(a, b, c)", "if"}, {"mulhi(a, b)", "i"}, {"popcount(a)", "i"}, {"reverse_bits(a)", "i"}, {"rhadd(a, b)", "i"}, {"rotate(a, b)", "i"}, {"subsat(a, b)", "i"},
        {"fabs(a)", "f"}, {"acos(sin(a))", "f"}, {"acosh(1 + fabs(a))", "f"}, {"asin(sin(a))", "f"}, {"asinh(a)", "f"}, {"atan(a)", "f"}, {"atan2(a, b)", "f"}, {"atanh(sin(a) * T(0.9))", "f"}, {"ceil(a)", "f"}, {"copysign(a, b)", "f"}, {"cos(a)", "f"}, {"cosh(a)", "f"}, {"cospi(a)", "f"}, {"divide(a, b)", "f"}, {"exp(a)", "f"}, {"exp10(a * T(0.2))", "f"}, {"exp2(a)", "f"},
        {"fdim(a, b)", "f"}, {"floor(a)", "f"}, {"fma(a, b, c)", "f"}, {"fmax3(a, b, c)", "f"}, {"fmedian3(a, b, c)", "f"}, {"fmin3(a, b, c)", "f"}, {"fmod(a, b)", "f"}, {"fract(a)", "f"}, {"[&] { int e; T m = frexp(a, e); return m + T(e); }()", "f"}, {"T(ilogb(a))", "f"}, {"ldexp(a, 3)", "f"}, {"log(fabs(a))", "f"}, {"log10(fabs(a))", "f"}, {"log2(fabs(a))", "f"},
        {"[&] { T w; T m = modf(a, w); return m + w * 2; }()", "f"}, {"nextafter(a, b)", "f"}, {"pow(fabs(a), b)", "f"}, {"powr(fabs(a), b)", "f"}, {"rint(a)", "f"}, {"round(a)", "f"}, {"rsqrt(fabs(a))", "f"}, {"sin(a)", "f"}, {"[&] { T w; T m = sincos(a, w); return m + w * 2; }()", "f"}, {"sinh(a)", "f"}, {"sinpi(a)", "f"}, {"sqrt(fabs(a))", "f"}, {"tan(a)", "f"}, {"tanh(a)", "f"}, {"tanpi(a)", "f"}, {"trunc(a)", "f"},
        {"precise::sin(a)", "f"}, {"precise::exp(a)", "f"}, {"precise::pow(fabs(a), b)", "f"}, {"mix(a, b, fract(c))", "f"}, {"saturate(a)", "f"}, {"sign(a)", "f"}, {"smoothstep(T(-1), T(4), a)", "f"}, {"step(a, b)", "f"}, {"T(isfinite(a))", "f"}, {"T(isinf(a / T(0)))", "f"}, {"T(isnan(a))", "f"}, {"T(isnormal(a))", "f"}, {"T(isordered(a, b))", "f"}, {"T(isunordered(a, b))", "f"}, {"T(signbit(a))", "f"}, {"select(a, b, c > a)", "if"},
        {"dot(vec<T, 3>(a, b, c), vec<T, 3>(c, b, a))", "f"}, {"length(vec<T, 3>(a, b, c))", "f"}, {"length_squared(vec<T, 3>(a, b, c))", "f"}, {"distance(vec<T, 2>(a, b), vec<T, 2>(c, a))", "f"}, {"distance_squared(vec<T, 2>(a, b), vec<T, 2>(c, a))", "f"}, {"normalize(vec<T, 3>(a, b, c)).y", "f"}, {"cross(vec<T, 3>(a, b, c), vec<T, 3>(c, a, b)).z", "f"}, {"reflect(vec<T, 3>(a, b, c), vec<T, 3>(c, a, b)).x", "f"}, {"refract(normalize(vec<T, 3>(a, b, c)), normalize(vec<T, 3>(c, a, b)), T(0.7)).x", "f"}, {"faceforward(vec<T, 3>(a, b, c), vec<T, 3>(c, a, b), vec<T, 3>(b, a, c)).x", "f"},
        {"T(determinant(matrix<T, 3, 3>(vec<T, 3>(a, b, c), vec<T, 3>(c, a, b), vec<T, 3>(b, b, a))))", "f"}, {"T(transpose(matrix<T, 2, 3>(vec<T, 3>(a, b, c), vec<T, 3>(c, a, b)))[1][1])", "f"},
        {"pack_float_to_unorm4x8(float4(a, b, c, 0.31))", "p"}, {"pack_float_to_snorm4x8(float4(a, b, c, -0.31))", "p"}, {"pack_float_to_unorm2x16(float2(a, b))", "p"}, {"pack_float_to_snorm2x16(float2(a, b))", "p"}, {"pack_float_to_unorm10a2(float4(a, b, c, 0.31))", "p"}, {"pack_float_to_srgb_unorm4x8(float4(a, b, c, 0.31))", "p"}, {"uint(pack_float_to_unorm565(float3(a, b, c)))", "p"},
        {"as_type<uint>(dot(unpack_unorm4x8_to_float(as_type<uint>(a)), float4(1, 2, 3, 4)))", "p"}, {"as_type<uint>(dot(unpack_snorm4x8_to_float(as_type<uint>(a)), float4(1, 2, 3, 4)))", "p"}, {"as_type<uint>(dot(unpack_unorm4x8_srgb_to_float(as_type<uint>(a)), float4(1, 2, 3, 4)))", "p"}, {"as_type<uint>(dot(unpack_unorm10a2_to_float(as_type<uint>(a)), float4(1, 2, 3, 4)))", "p"}, {"as_type<uint>(dot(unpack_unorm2x16_to_float(as_type<uint>(a)), float2(1, 2)))", "p"}, {"as_type<uint>(dot(unpack_snorm2x16_to_float(as_type<uint>(a)), float2(1, 2)))", "p"},
    };
    int left = 0, asked = 0; std::map<std::string, std::string> seen;
    for (const F &f : fs) for (int t = 0; t < 10; ++t) {
        const bool real = t >= 8; const char *type = real ? (t == 8 ? "float" : "half") : kTypes[t]; if (*f.types == 'p') { if (t != 8) continue; } else if (*f.types == 'w') { if (t != 4 && t != 5) continue; } else if (!strchr(f.types, real ? 'f' : 'i')) continue;
        ++asked; std::string o = "#include <metal_stdlib>\nusing namespace metal;\n"; for (uint32_t i = 0; i < kIn; ++i) o += "constant uint c" + std::to_string(i) + " [[function_constant(" + std::to_string(i) + ")]];\n"; o += std::string("using T = ") + type + ";\nkernel void go(device uint *out [[buffer(0)]]) {\n";
        for (uint32_t i = 0; i < kOut; ++i) { const std::string n = std::to_string(i), x = "c" + std::to_string(i % kIn), y = "c" + std::to_string((i * 5 + 1) % kIn), z = "c" + std::to_string((i * 3 + 2) % kIn);
            const auto arg = [&](const std::string &c) { return real ? "T(float(int(" + c + ")) * 2.3e-9f)" : "T(" + c + (t >= 6 ? " * 0x100000003ul)" : ")"); };
            o += "{ const T a = " + arg(x) + ", b = " + arg(y) + ", c = " + arg(z) + "; const auto r = " + f.text + "; out[" + n + "] = " + (real && *f.types != 'p' ? "as_type<uint>(float(r))" : t >= 6 && !real ? "uint(r) ^ uint(ulong(r) >> 32)" : "uint(r)") + "; }\n"; }
        const uint32_t in[kIn] = {0x9e3779b9u, 0x31415926u, 0xfffffffeu, 0x7fffffffu, 0x80000001u, 0x00abcdefu}; const Answer r = p.ask(o + "}\n", in); if (r.how == Answer::Same) continue;
        std::string say; double worst = 0;
        if (r.how == Answer::Differs) { for (uint32_t i = 0; i < kOut; ++i) { float g, w; memcpy(&g, r.got + i, 4); memcpy(&w, r.want + i, 4); double d = r.got[i] == r.want[i] || (g != g && w != w) ? 0 : !real || *f.types == 'p' && !strstr(f.text, "unpack") ? (llabs((long long)r.got[i] - r.want[i]) <= 1 && real ? 0 : 9) : fabs(g - w) / fmax(fabs(w), 1e-2); if (d != d) d = 9; if (d > worst) { worst = d; char b[120]; snprintf(b, sizeof b, real ? "%g, not %g" : "%.0f, not %.0f", real && *f.types != 'p' ? g : (double)r.got[i], real && *f.types != 'p' ? w : (double)r.want[i]); say = b; } } if (worst < (t == 9 ? 0.02 : 1e-4)) continue; say = "differs: " + say; }
        else say = r.how == Answer::Refused ? "refused: " + r.text : r.how == Answer::Open ? "not worked out" : "Apple's: " + r.text.substr(0, 300);
        ++left; if (seen[std::string(f.text) + say.substr(0, 9)].empty()) printf("%s: %s: %s\n", type, f.text, say.c_str()); else printf("  %s too\n", type); seen[std::string(f.text) + say.substr(0, 9)] = "x"; if (getenv("SHOW") && r.how == Answer::Open) puts(r.text.c_str());
    }
    printf("%d functions and types, %d open\n", asked, left); return left;
}
} // namespace
int main(int argc, char **argv) {
    @autoreleasepool {
        const uint32_t programs = argc > 1 ? atoi(argv[1]) : 200, first = argc > 2 ? atoi(argv[2]) : 1, statements = argc > 3 ? atoi(argv[3]) : 24; uint32_t bad = 0, refused = 0, open = 0, theirs = 0;
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        NmAirCompiler *cc = nullptr; if (nm_air_compiler_create(NM_AIR_CHIP_ADRENO_840, &cc)) return 2; NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"foldtest-%d.metallib", getpid()]]];
        Pair p{dev, [dev newCommandQueue], [dev newBufferWithLength:kOut * 4 options:MTLResourceStorageModeShared], cc, file};
        if (argc > 1 && !strcmp(argv[1], "each")) { const int left = each(p); [NSFileManager.defaultManager removeItemAtURL:file error:nil]; return left != 0; }
        for (uint32_t seed = first; seed < first + programs; ++seed) @autoreleasepool {
            rnd.seed(seed); const std::string src = source(statements); uint32_t in[kIn]; for (uint32_t &x : in) x = any(4) ? rnd() : any(9);
            const Answer r = p.ask(src, in); if (r.how == Answer::Same) continue;
            if (r.how == Answer::NoSource) { ++theirs; printf("program %u is too much for Apple's compiler: %s\n", seed, r.text.substr(0, 200).c_str()); if (getenv("SHOW")) puts(src.c_str()); continue; }
            if (r.how == Answer::Open) ++open; else if (r.how == Answer::Refused) { ++refused; printf("program %u refused: %s\n", seed, r.text.c_str()); } else { ++bad; printf("program %u:", seed); for (uint32_t i = 0; i < kOut; ++i) if (r.got[i] != r.want[i]) printf(" v%u %08x, not %08x;", i, r.got[i], r.want[i]); puts(""); }
            if (getenv("SHRINK") && r.how == Answer::Differs) { // without every line that it also fails without
                std::vector<std::string> lines; std::istringstream all(src); for (std::string l; std::getline(all, l);) lines.push_back(l); const auto join = [&] { std::string o; for (const std::string &l : lines) o += l + "\n"; return o; };
                Answer last = r; for (bool again = true; again;) { again = false; for (size_t i = lines.size(); i-- > 0;) { const std::string l = lines[i]; if (l.rfind("v", 0) && l.rfind("for", 0) && l.rfind("switch", 0) && l.rfind("if", 0)) continue; lines.erase(lines.begin() + i); const Answer a = p.ask(join(), in); if (a.how == Answer::Differs) { again = true; last = a; } else lines.insert(lines.begin() + i, l); } }
                for (uint32_t i = 0; i < kIn; ++i) printf("c%u = 0x%08x ", i, in[i]); puts(""); for (const std::string &l : lines) if (l.rfind("out", 0) && l.rfind("constant", 0) && l.rfind("#", 0) && l.rfind("using", 0)) puts(l.c_str()); for (uint32_t i = 0; i < kOut; ++i) if (last.got[i] != last.want[i]) printf("  v%u %08x, not %08x\n", i, last.got[i], last.want[i]);
            } else if (getenv("SHOW")) { for (uint32_t i = 0; i < kIn; ++i) printf("c%u = 0x%08x ", i, in[i]); printf("\n%s", src.c_str()); }
        }
        [NSFileManager.defaultManager removeItemAtURL:file error:nil]; printf("%u programs of %u statements: %u differ from %s, %u refused, %u not worked out to the end, %u too much for Apple's compiler\n", programs, statements, bad, dev.name.UTF8String, refused, open, theirs); return bad || refused;
    }
}
