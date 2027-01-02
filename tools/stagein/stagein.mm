// stagein: kernels that take their attributes through a description ([[stage_in]], MTLStageInputOutputDescriptor), as SceneKit moves its characters. Every format into
// every type that Metal allows, every step, rates, index buffers, regions, and what may change between two dispatches. The CPU knows the answers; an M1 gives them too.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal tools/stagein/stagein.mm -o stagein && ./stagein
// The element of a thread, measured on an M1 Pro: origin + min(thread / rate, size - 1), x or y; with an index buffer origin + index[that]; 0 for a constant. Without a
// region origin and size are 0, and nothing ends. What the format has too little of becomes 0, 0, 1.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <functional>
#include <string>
#include <vector>

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static unsigned cases, wrong;
static void say(const std::string &name, const std::string &what)
{
    ++cases;
    if (!what.empty()) ++wrong, printf("%-46s %s\n", name.c_str(), what.c_str());
}

// ---------------------------------------------------------------- what lies in the memory, read by the CPU
struct Number {double f = 0; int64_t i = 0;};
static float small(uint32_t bits, unsigned mantissa)        // 5 bits of exponent, no sign
{
    const uint32_t m = bits & ((1u << mantissa) - 1), e = bits >> mantissa & 31;
    if (e == 31) return m ? NAN : INFINITY;
    return e ? std::ldexp(1.0f + float(m) / (1u << mantissa), int(e) - 15) : std::ldexp(float(m) / (1u << mantissa), -14);
}
// One component of a format. kind: 0 float, 1 whole, 2 normalized; sign; bits.
static Number component(const uint8_t *at, unsigned kind, bool sign, unsigned bits)
{
    Number n;
    if (bits == 32) { uint32_t u; memcpy(&u, at, 4); float f; memcpy(&f, at, 4); n.f = f; n.i = sign ? int32_t(u) : int64_t(u); return n; }
    uint32_t u = at[0] | (bits == 16 ? at[1] << 8 : 0);
    if (!kind) { n.f = small(u & 0x7fff, 10) * (u >> 15 ? -1.0 : 1.0); return n; }
    n.i = sign ? (bits == 16 ? int64_t(int16_t(u)) : int64_t(int8_t(u))) : int64_t(u);
    n.f = kind == 1 ? double(n.i) : sign ? std::max(-1.0, double(n.i) / double((1 << (bits - 1)) - 1)) : double(n.i) / double((1 << bits) - 1);
    return n;
}
struct Format {const char *name; MTLAttributeFormat first; unsigned count, parts, kind; bool sign; unsigned bits;};
static const Format kFormats[] = {
    {"uchar", MTLAttributeFormatUChar2, 3, 2, 1, false, 8}, {"char", MTLAttributeFormatChar2, 3, 2, 1, true, 8},
    {"uchar norm", MTLAttributeFormatUChar2Normalized, 3, 2, 2, false, 8}, {"char norm", MTLAttributeFormatChar2Normalized, 3, 2, 2, true, 8},
    {"ushort", MTLAttributeFormatUShort2, 3, 2, 1, false, 16}, {"short", MTLAttributeFormatShort2, 3, 2, 1, true, 16},
    {"ushort norm", MTLAttributeFormatUShort2Normalized, 3, 2, 2, false, 16}, {"short norm", MTLAttributeFormatShort2Normalized, 3, 2, 2, true, 16},
    {"half", MTLAttributeFormatHalf2, 3, 2, 0, true, 16}, {"float", MTLAttributeFormatFloat, 4, 1, 0, true, 32},
    {"int", MTLAttributeFormatInt, 4, 1, 1, true, 32}, {"uint", MTLAttributeFormatUInt, 4, 1, 1, false, 32},
    {"uchar", MTLAttributeFormatUChar, 1, 1, 1, false, 8}, {"char", MTLAttributeFormatChar, 1, 1, 1, true, 8},
    {"uchar norm", MTLAttributeFormatUCharNormalized, 1, 1, 2, false, 8}, {"char norm", MTLAttributeFormatCharNormalized, 1, 1, 2, true, 8},
    {"ushort", MTLAttributeFormatUShort, 1, 1, 1, false, 16}, {"short", MTLAttributeFormatShort, 1, 1, 1, true, 16},
    {"ushort norm", MTLAttributeFormatUShortNormalized, 1, 1, 2, false, 16}, {"short norm", MTLAttributeFormatShortNormalized, 1, 1, 2, true, 16},
    {"half", MTLAttributeFormatHalf, 1, 1, 0, true, 16},
    {"int1010102", MTLAttributeFormatInt1010102Normalized, 1, 4, 3, true, 32}, {"uint1010102", MTLAttributeFormatUInt1010102Normalized, 1, 4, 3, false, 32},
    {"bgra", MTLAttributeFormatUChar4Normalized_BGRA, 1, 4, 4, false, 32}, {"rg11b10", MTLAttributeFormatFloatRG11B10, 1, 3, 5, false, 32},
    {"rgb9e5", MTLAttributeFormatFloatRGB9E5, 1, 3, 6, false, 32},
};
static void read(const Format &f, unsigned parts, const uint8_t *at, Number (&out)[4])
{
    out[0] = out[1] = out[2] = {}; out[3] = {1, 1};
    uint32_t w; memcpy(&w, at, 4);
    if (f.kind < 3) { for (unsigned n = 0; n < parts; ++n) out[n] = component(at + n * f.bits / 8, f.kind, f.sign, f.bits); return; }
    if (f.kind == 3) for (unsigned n = 0; n < 4; ++n) {
        const unsigned bits = n == 3 ? 2 : 10; const uint32_t u = w >> 10 * n & ((1u << bits) - 1);
        const int s = int(u << (32 - bits)) >> (32 - bits);
        out[n].f = f.sign ? std::max(-1.0, double(s) / ((1 << (bits - 1)) - 1)) : double(u) / ((1 << bits) - 1);
    }
    if (f.kind == 4) for (unsigned n = 0; n < 4; ++n) out[n].f = at[n < 3 ? 2 - n : 3] / 255.0;
    if (f.kind == 5) out[0].f = small(w & 2047, 6), out[1].f = small(w >> 11 & 2047, 6), out[2].f = small(w >> 22, 5);
    if (f.kind == 6) for (unsigned n = 0; n < 3; ++n) out[n].f = std::ldexp(double(w >> 9 * n & 511), int(w >> 27) - 24);
}

// ---------------------------------------------------------------- a dispatch
static id<MTLFunction> function(NSString *source, MTLFunctionConstantValues *values = nil)
{
    NSError *error = nil;
    id<MTLLibrary> library = [device newLibraryWithSource:[@"#include <metal_stdlib>\nusing namespace metal;\n" stringByAppendingString:source] options:nil error:&error];
    if (!library) { printf("%s\n", error.localizedDescription.UTF8String); exit(2); }
    return values ? [library newFunctionWithName:@"k" constantValues:values error:&error] : [library newFunctionWithName:@"k"];
}
static id<MTLComputePipelineState> pipeline(id<MTLFunction> f, MTLStageInputOutputDescriptor *d, std::string &why)
{
    MTLComputePipelineDescriptor *p = [MTLComputePipelineDescriptor new];
    p.computeFunction = f; p.stageInputDescriptor = d;
    NSError *error = nil;
    id<MTLComputePipelineState> s = [device newComputePipelineStateWithDescriptor:p options:0 reflection:nil error:&error];
    if (!s) why = std::string("refused: ") + (error.localizedDescription.UTF8String ?: "no reason");
    return s;
}
static std::string run(const std::function<void(id<MTLCommandBuffer>)> &fill)
{
    id<MTLCommandBuffer> b = [queue commandBuffer];
    fill(b);
    [b commit]; [b waitUntilCompleted];
    return b.status == MTLCommandBufferStatusCompleted ? "" : std::string("stopped: ") + (b.error.localizedDescription.UTF8String ?: "?");
}
static id<MTLBuffer> buffer(const void *bytes, size_t size) { return bytes ? [device newBufferWithBytes:bytes length:size options:0] : [device newBufferWithLength:size options:0]; }
static MTLStageInputOutputDescriptor *one(MTLAttributeFormat format, MTLStepFunction step, NSUInteger stride, NSUInteger offset = 0, NSUInteger rate = 1)
{
    MTLStageInputOutputDescriptor *d = [MTLStageInputOutputDescriptor stageInputOutputDescriptor];
    d.attributes[0].format = format; d.attributes[0].offset = offset; d.attributes[0].bufferIndex = 3;
    d.layouts[3].stride = stride; d.layouts[3].stepFunction = step; d.layouts[3].stepRate = step == MTLStepFunctionConstant ? 0 : rate;
    return d;
}

// ---------------------------------------------------------------- every format into every type
static void formats()
{
    constexpr unsigned kThreads = 64;
    std::vector<uint8_t> bytes(kThreads * 20 + 64);
    uint32_t x = 12345;
    for (auto &b : bytes) x = x * 1664525 + 1013904223, b = uint8_t(x >> 24);
    id<MTLBuffer> in = buffer(bytes.data(), bytes.size());
    for (const char *type : {"float", "half", "int", "uint", "short", "ushort", "char", "uchar"}) for (unsigned width : {1u, 2u, 3u, 4u}) {
        const std::string t(type); const bool fp = t == "float" || t == "half", sign = t[0] != 'u'; const unsigned bits = t == "float" || t == "int" || t == "uint" ? 32 : t.find("char") != t.npos ? 8 : 16;
        NSString *full = width > 1 ? [NSString stringWithFormat:@"%s%u", type, width] : @(type), *wide = fp ? @"float" : sign ? @"int" : @"uint";
        NSMutableString *parts = [NSMutableString string];
        for (unsigned n = 0; n < 4; ++n) [parts appendFormat:@"%s%@", n ? ", " : "", n < width ? [NSString stringWithFormat:@"%@(%@)", wide, width > 1 ? [NSString stringWithFormat:@"in.a[%u]", n] : @"in.a"] : @"0"];
        id<MTLFunction> f = function([NSString stringWithFormat:@"struct In { %@ a [[attribute(0)]]; };\nkernel void k(In in [[stage_in]], device %@4 *out [[buffer(1)]], uint at [[thread_position_in_grid]]) { out[at] = %@4(%@); }", full, wide, wide, parts]);
        for (const Format &format : kFormats) for (unsigned more = 0; more < format.count; ++more) {
            if (fp ? format.kind == 1 && format.bits == 32 : format.kind != 1 || format.sign != sign) continue;     // Metal refuses these itself
            const unsigned count = format.parts + more;
            const std::string name = std::string(format.name) + (format.kind < 3 ? std::to_string(count) : "") + " as " + full.UTF8String;
            std::string why;
            id<MTLComputePipelineState> s = pipeline(f, one(MTLAttributeFormat(format.first + more), MTLStepFunctionThreadPositionInGridX, 20, 4), why);
            if (!s) { say(name, why); continue; }
            id<MTLBuffer> out = buffer(nullptr, kThreads * 16);
            why = run([&](id<MTLCommandBuffer> b) {
                id<MTLComputeCommandEncoder> e = [b computeCommandEncoder];
                [e setComputePipelineState:s]; [e setBuffer:in offset:0 atIndex:3]; [e setBuffer:out offset:0 atIndex:1];
                [e dispatchThreads:MTLSizeMake(kThreads, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)]; [e endEncoding];
            });
            unsigned bad = 0; char first[120] = "";
            for (unsigned i = 0; i < kThreads && why.empty(); ++i) {
                Number want[4]; read(format, count, bytes.data() + i * 20 + 4, want);
                for (unsigned n = 0; n < width; ++n) {
                    bool same;
                    double got;
                    if (fp) {
                        const float g = ((const float *)out.contents)[i * 4 + n]; got = g;
                        // a half holds 11 bits, and what is too small for it may be 0
                        const double w = want[n].f, slack = bits == 16 ? std::abs(w) / 1024 + 6.2e-5 : std::abs(w) * 2.4e-7 + 1.2e-38;
                        same = std::isnan(w) ? true : std::abs(w) > 65000 && bits == 16 ? std::abs(g) > 64000 : std::isinf(w) ? std::isinf(g) : std::abs(g - w) <= slack;
                    } else {
                        int64_t w = want[n].i; const int32_t g = ((const int32_t *)out.contents)[i * 4 + n]; got = g;
                        w = bits == 8 ? sign ? int8_t(w) : uint8_t(w) : bits == 16 ? sign ? int16_t(w) : uint16_t(w) : w;
                        same = uint32_t(g) == uint32_t(w);
                    }
                    if (!same && !bad++) snprintf(first, sizeof first, ", first thread %u part %u: %g instead of %g", i, n, got, fp ? want[n].f : double(want[n].i));
                }
            }
            say(name, !why.empty() ? why : bad ? std::to_string(bad) + " wrong" + first : "");
        }
    }
}

// ---------------------------------------------------------------- which element a thread gets
constexpr unsigned kWide = 37, kHigh = 5, kElements = 4096;
static const char kPlace[] = "struct In { uint a [[attribute(0)]]; };\nkernel void k(In in [[stage_in]], device uint4 *out [[buffer(1)]], uint2 at [[thread_position_in_grid]], uint3 size [[grid_size]], uint3 origin [[grid_origin]])"
                             "{ out[at.y * 37 + at.x] = uint4(in.a, size.x | size.y << 16, origin.x | origin.y << 16, size.z | origin.z << 16); }";
struct Place {
    const char *name; MTLStepFunction step; unsigned rate = 1; unsigned region[6] = {}; unsigned stride = 4, offset = 0, bound = 0; bool wide = false;       // region: origin, size
    bool dynamic = false, indirect = false, bytes = false;
};
static std::vector<uint32_t> elements() { std::vector<uint32_t> v(kElements); for (unsigned n = 0; n < kElements; ++n) v[n] = n * 7 + 1; return v; }
static uint32_t indexAt(unsigned n) { return (n * 29 + 11) % 200; }
static id<MTLBuffer> indices(bool wide)
{
    id<MTLBuffer> b = buffer(nullptr, 1024);
    for (unsigned n = 0; n < 256; ++n) wide ? void(((uint32_t *)b.contents)[n] = indexAt(n)) : void(((uint16_t *)b.contents)[n] = uint16_t(indexAt(n)));
    return b;
}
static bool indexed(MTLStepFunction s) { return s == MTLStepFunctionThreadPositionInGridXIndexed || s == MTLStepFunctionThreadPositionInGridYIndexed; }
static MTLStageInputOutputDescriptor *described(const Place &p)
{
    MTLStageInputOutputDescriptor *d = one(MTLAttributeFormatUInt, p.step, p.dynamic ? MTLBufferLayoutStrideDynamic : p.stride, p.offset, p.rate);
    if (indexed(p.step)) d.indexBufferIndex = 7, d.indexType = p.wide ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16;
    return d;
}
static std::string look(const Place &p, id<MTLBuffer> out, size_t from = 0)
{
    const auto v = elements(); const auto *got = (const uint32_t *)((const uint8_t *)out.contents + from);
    const bool y = p.step == MTLStepFunctionThreadPositionInGridY || p.step == MTLStepFunctionThreadPositionInGridYIndexed;
    unsigned bad = 0; char first[140] = "";
    for (unsigned r = 0; r < kHigh; ++r) for (unsigned c = 0; c < kWide; ++c, got += 4) {
        uint32_t element = 0;
        if (p.step != MTLStepFunctionConstant) {
            element = std::min((y ? r : c) / p.rate, p.region[3 + y] - 1);
            if (indexed(p.step)) element = indexAt(element);
            element += p.region[y];
        }
        const uint32_t want[4] = {v[(element * p.stride + p.offset + p.bound) / 4], p.region[3] | p.region[4] << 16, p.region[0] | p.region[1] << 16, p.region[5] | p.region[2] << 16};
        for (unsigned n = 0; n < 4; ++n) if (got[n] != want[n] && !bad++) snprintf(first, sizeof first, ", first thread %u,%u word %u: %u instead of %u", c, r, n, got[n], want[n]);
    }
    return bad ? std::to_string(bad) + " wrong" + first : "";
}
static void bind(id<MTLComputeCommandEncoder> e, const Place &p, id<MTLBuffer> in)
{
    if (p.bytes) { const auto v = elements(); p.dynamic ? [e setBytes:(const uint8_t *)v.data() + p.bound length:4096 attributeStride:p.stride atIndex:3] : [e setBytes:(const uint8_t *)v.data() + p.bound length:4096 atIndex:3]; }
    else p.dynamic ? [e setBuffer:in offset:p.bound attributeStride:p.stride atIndex:3] : [e setBuffer:in offset:p.bound atIndex:3];
    if (indexed(p.step)) [e setBuffer:indices(p.wide) offset:0 atIndex:7];
    const unsigned *r = p.region;
    if (p.indirect) { uint32_t words[10] = {9, 9, 9, 9, r[0], r[1], r[2], r[3], r[4], r[5]}; [e setStageInRegionWithIndirectBuffer:buffer(words, sizeof words) indirectBufferOffset:16]; }
    else if (r[3]) [e setStageInRegion:MTLRegionMake3D(r[0], r[1], r[2], r[3], r[4], r[5])];
}
static void go(id<MTLComputeCommandEncoder> e, id<MTLBuffer> out, size_t from = 0)
{
    [e setBuffer:out offset:from atIndex:1];
    [e dispatchThreads:MTLSizeMake(kWide, kHigh, 1) threadsPerThreadgroup:MTLSizeMake(8, 4, 1)];
}
constexpr size_t kOut = kWide * kHigh * 16;
static void places()
{
    const auto X = MTLStepFunctionThreadPositionInGridX, Y = MTLStepFunctionThreadPositionInGridY, XI = MTLStepFunctionThreadPositionInGridXIndexed, YI = MTLStepFunctionThreadPositionInGridYIndexed;
    const Place all[] = {
        {"x", X}, {"y", Y}, {"constant", MTLStepFunctionConstant}, {"x, rate 3", X, 3}, {"y, rate 2", Y, 2},
        {"x, stride 12 offset 8", X, 1, {}, 12, 8}, {"x, bound at 64", X, 1, {}, 8, 4, 64}, {"x, 16-bit index", XI}, {"y, 16-bit index", YI},
        {"x, 32-bit index", XI, 1, {}, 4, 0, 0, true}, {"y, 32-bit index, rate 2", YI, 2, {}, 8, 0, 0, true}, {"x, region of the grid", X, 1, {0, 0, 0, kWide, kHigh, 1}},
        {"x, region from 5,2", X, 1, {5, 2, 1, kWide, kHigh, 1}}, {"y, region from 5,2", Y, 1, {5, 2, 3, kWide, kHigh, 1}}, {"x, small region", X, 1, {5, 2, 0, 4, 2, 1}},
        {"y, small region", Y, 1, {5, 2, 0, 4, 2, 1}}, {"x, small region, rate 2", X, 2, {5, 2, 0, 3, 2, 1}}, {"y, small region, rate 2", Y, 2, {5, 2, 0, 3, 2, 1}},
        {"x, index, region", XI, 1, {5, 2, 0, 9, 2, 1}}, {"y, index, region", YI, 1, {5, 2, 0, 9, 2, 1}, 4, 0, 0, true}, {"constant, region", MTLStepFunctionConstant, 1, {5, 2, 0, 9, 2, 1}},
        {"x, stride at run time", X, 1, {}, 12, 4, 0, false, true}, {"x, bytes", X, 1, {}, 8, 4, 0, false, false, false, true}, {"x, bytes, stride at run time", X, 1, {}, 16, 0, 0, false, true, false, true},
        {"x, region from a buffer", X, 1, {7, 1, 2, 20, 3, 1}, 4, 0, 0, false, false, true}, {"y, index, region from a buffer", YI, 1, {7, 1, 2, 20, 3, 1}, 4, 0, 0, false, false, true},
    };
    const auto v = elements(); id<MTLBuffer> in = buffer(v.data(), v.size() * 4);
    id<MTLFunction> f = function(@(kPlace));
    for (const Place &p : all) {
        std::string why; id<MTLComputePipelineState> s = pipeline(f, described(p), why);        // one function, another program for each description
        if (!s) { say(p.name, why); continue; }
        id<MTLBuffer> out = buffer(nullptr, kOut);
        why = run([&](id<MTLCommandBuffer> b) { id<MTLComputeCommandEncoder> e = [b computeCommandEncoder]; [e setComputePipelineState:s]; bind(e, p, in); go(e, out); [e endEncoding]; });
        say(p.name, why.empty() ? look(p, out) : why);
    }

    // One encoder, one pipeline: only the region changes, then only the stride.
    {
        Place a{"", X, 1, {}, 4}, b{"", X, 1, {3, 0, 0, 10, 1, 1}, 4}, c{"", X, 1, {3, 0, 0, 10, 1, 1}, 12}; a.dynamic = b.dynamic = c.dynamic = true;
        std::string why; id<MTLComputePipelineState> s = pipeline(f, described(a), why);
        id<MTLBuffer> out = buffer(nullptr, kOut * 3);
        if (s) why = run([&](id<MTLCommandBuffer> cb) {
            id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:s];
            bind(e, a, in); go(e, out, 0); [e setStageInRegion:MTLRegionMake3D(3, 0, 0, 10, 1, 1)]; go(e, out, kOut); [e setBufferOffset:0 attributeStride:12 atIndex:3]; go(e, out, kOut * 2); [e endEncoding];
        });
        say("same encoder, no region", why.empty() ? look(a, out) : why); say("same encoder, then a region", why.empty() ? look(b, out, kOut) : why); say("same encoder, then a stride", why.empty() ? look(c, out, kOut * 2) : why);
    }
    // The GPU itself writes the region, and the elements, just before.
    {
        Place p{"", X, 1, {7, 0, 0, 20, 5, 1}};
        std::string why; id<MTLComputePipelineState> s = pipeline(f, described(p), why), w = nil;
        if (s) w = pipeline(function(@"kernel void k(device uint *region [[buffer(0)]], device uint *v [[buffer(1)]], uint at [[thread_position_in_grid]]) { const uint r[] = {7, 0, 0, 20, 5, 1}; if (at < 6) region[at] = r[at]; v[at] = at * 7 + 1; }"), nil, why);
        id<MTLBuffer> region = buffer(nullptr, 64), fresh = buffer(nullptr, kElements * 4), out = buffer(nullptr, kOut);
        if (w) why = run([&](id<MTLCommandBuffer> cb) {
            id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:w]; [e setBuffer:region offset:0 atIndex:0]; [e setBuffer:fresh offset:0 atIndex:1];
            [e dispatchThreads:MTLSizeMake(kElements, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [e setComputePipelineState:s]; [e setBuffer:fresh offset:0 atIndex:3]; [e setStageInRegionWithIndirectBuffer:region indirectBufferOffset:0]; go(e, out); [e endEncoding];
        });
        say("region and elements from the GPU", why.empty() ? look(p, out) : why);
    }
}

// ---------------------------------------------------------------- as a game does it: several attributes from two buffers, and one that a constant switches off
static void skin()
{
    struct Vertex {float p[3]; int16_t n[4]; uint8_t bones[4], weights[4];}; static_assert(sizeof(Vertex) == 28);
    constexpr unsigned kVertices = 1000;
    std::vector<Vertex> v(kVertices); std::vector<float> extra(kVertices * 2), bones(16 * 4);
    for (unsigned i = 0; i < kVertices; ++i) {
        for (unsigned c = 0; c < 3; ++c) v[i].p[c] = float(i) * 0.25f + float(c);
        for (unsigned c = 0; c < 4; ++c) v[i].n[c] = int16_t(i * 31 - 12000 + c), v[i].bones[c] = uint8_t((i + c * 5) % 16), v[i].weights[c] = uint8_t(i * (c + 1));
        extra[i * 2] = float(i); extra[i * 2 + 1] = -float(i);
    }
    for (unsigned b = 0; b < 64; ++b) bones[b] = float(b % 7) - 3;
    NSString *source = @"constant bool with [[function_constant(0)]];\n"
        "struct In { float3 p [[attribute(0)]]; half3 n [[attribute(1)]]; uint4 bones [[attribute(2)]]; float4 weights [[attribute(3)]]; float2 extra [[attribute(4), function_constant(with)]]; };\n"
        "kernel void k(In in [[stage_in]], constant float4 *bone [[buffer(0)]], device float4 *out [[buffer(1)]], uint at [[thread_position_in_grid]]) {\n"
        "  float3 p = 0; for (int i = 0; i < 4; ++i) p += in.weights[i] * (in.p + bone[in.bones[i]].xyz); out[at * 2] = float4(p, with ? in.extra.x - in.extra.y : 5); out[at * 2 + 1] = float4(float3(in.n), 1); }";
    for (bool with : {false, true}) {
        MTLFunctionConstantValues *values = [MTLFunctionConstantValues new]; [values setConstantValue:&with type:MTLDataTypeBool atIndex:0];
        const std::string name = with ? "a skinned body, with the switched attribute" : "a skinned body, without it";
        MTLStageInputOutputDescriptor *d = [MTLStageInputOutputDescriptor stageInputOutputDescriptor];
        const MTLAttributeFormat f[] = {MTLAttributeFormatFloat3, MTLAttributeFormatShort4Normalized, MTLAttributeFormatUChar4, MTLAttributeFormatUChar4Normalized}; const unsigned at[] = {0, 12, 20, 24};
        for (unsigned n = 0; n < 4; ++n) d.attributes[n].format = f[n], d.attributes[n].offset = at[n], d.attributes[n].bufferIndex = 20;
        if (with) d.attributes[4].format = MTLAttributeFormatFloat2, d.attributes[4].bufferIndex = 30, d.layouts[30].stride = 8, d.layouts[30].stepFunction = MTLStepFunctionThreadPositionInGridX, d.layouts[30].stepRate = 1;
        d.layouts[20].stride = 28; d.layouts[20].stepFunction = MTLStepFunctionThreadPositionInGridX; d.layouts[20].stepRate = 1;
        id<MTLFunction> fn = function(source, values);
        if (!fn) { say(name, "no function"); continue; }
        if (fn.stageInputAttributes.count != (with ? 5u : 4u) && fn.stageInputAttributes.count != 5) say(name + ": its attributes", std::to_string(fn.stageInputAttributes.count));
        std::string why; id<MTLComputePipelineState> s = pipeline(fn, d, why);
        if (!s) { say(name, why); continue; }
        id<MTLBuffer> out = buffer(nullptr, kVertices * 32), in = buffer(v.data(), v.size() * sizeof v[0]), more = buffer(extra.data(), extra.size() * 4);
        why = run([&](id<MTLCommandBuffer> b) {
            id<MTLComputeCommandEncoder> e = [b computeCommandEncoder]; [e setComputePipelineState:s]; [e setBuffer:in offset:0 atIndex:20]; [e setBuffer:more offset:0 atIndex:30]; [e setBytes:bones.data() length:256 atIndex:0]; [e setBuffer:out offset:0 atIndex:1];
            [e setStageInRegion:MTLRegionMake1D(0, kVertices)]; [e dispatchThreads:MTLSizeMake(kVertices, 1, 1) threadsPerThreadgroup:MTLSizeMake(s.threadExecutionWidth, 1, 1)]; [e endEncoding];
        });
        unsigned bad = 0;
        for (unsigned i = 0; i < kVertices && why.empty(); ++i) {
            const float *g = (const float *)out.contents + i * 8; double want[8] = {0, 0, 0, with ? 2.0 * i : 5, 0, 0, 0, 1};
            for (unsigned c = 0; c < 3; ++c) { for (unsigned n = 0; n < 4; ++n) want[c] += v[i].weights[n] / 255.0 * (v[i].p[c] + bones[v[i].bones[n] * 4 + c]); want[4 + c] = std::max(-1.0, v[i].n[c] / 32767.0); }
            for (unsigned n = 0; n < 8; ++n) bad += !(std::abs(g[n] - want[n]) <= std::abs(want[n]) * 1e-5 + (n > 3 ? 1e-3 : 2e-4));
        }
        say(name, why.empty() ? bad ? std::to_string(bad) + " of 8000 wrong" : "" : why);
    }
}

int main()
{
    @autoreleasepool {
        device = MTLCreateSystemDefaultDevice(); queue = [device newCommandQueue];
        formats(); places(); skin();
        printf("%s: %u of %u cases wrong\n", device.name.UTF8String, wrong, cases);
    }
    return wrong != 0;
}
