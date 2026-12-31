// tools/formattest: is a picture format the same thing here as on Apple's chips? Every format is written by a kernel, drawn into, blended, averaged from 4 samples, copied and read, with 4096
// pixels of values that are easy to get wrong: halfway between two steps, below 0, above 1, tiny, huge, infinite, no number.
//   formattest OUT [NAMEPART]       runs everything (or the cases with NAMEPART) and writes the results to a file, on any Mac
//   formattest compare A B [STEPS]  what differs by more than STEPS (default 0) steps of the format
//   formattest show A B CASE        the first pixels of one case that differ
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Metal -framework Foundation formattest.mm -o formattest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <map>
#include <string>
#include <vector>

enum Kind { F, U, S };   // what a shader sees: float, uint, int
// bits: how the channels lie in a pixel, low bits first; f = floating point
struct Format { const char *name; MTLPixelFormat f; uint32_t bytes; Kind kind; std::vector<uint32_t> bits; bool fp; };
static const std::vector<Format> &formats() {
    static const std::vector<Format> v = {
#define X(n, b, k, fp, ...) {#n, MTLPixelFormat##n, b, k, {__VA_ARGS__}, fp}
        X(A8Unorm, 1, F, 0, 8), X(R8Unorm, 1, F, 0, 8), X(R8Unorm_sRGB, 1, F, 0, 8), X(R8Snorm, 1, F, 0, 8), X(R8Uint, 1, U, 0, 8), X(R8Sint, 1, S, 0, 8),
        X(R16Unorm, 2, F, 0, 16), X(R16Snorm, 2, F, 0, 16), X(R16Uint, 2, U, 0, 16), X(R16Sint, 2, S, 0, 16), X(R16Float, 2, F, 1, 16),
        X(RG8Unorm, 2, F, 0, 8, 8), X(RG8Unorm_sRGB, 2, F, 0, 8, 8), X(RG8Snorm, 2, F, 0, 8, 8), X(RG8Uint, 2, U, 0, 8, 8), X(RG8Sint, 2, S, 0, 8, 8),
        X(B5G6R5Unorm, 2, F, 0, 5, 6, 5), X(A1BGR5Unorm, 2, F, 0, 1, 5, 5, 5), X(ABGR4Unorm, 2, F, 0, 4, 4, 4, 4), X(BGR5A1Unorm, 2, F, 0, 5, 5, 5, 1),
        X(R32Uint, 4, U, 0, 32), X(R32Sint, 4, S, 0, 32), X(R32Float, 4, F, 1, 32), X(RG16Unorm, 4, F, 0, 16, 16), X(RG16Snorm, 4, F, 0, 16, 16),
        X(RG16Uint, 4, U, 0, 16, 16), X(RG16Sint, 4, S, 0, 16, 16), X(RG16Float, 4, F, 1, 16, 16),
        X(RGBA8Unorm, 4, F, 0, 8, 8, 8, 8), X(RGBA8Unorm_sRGB, 4, F, 0, 8, 8, 8, 8), X(RGBA8Snorm, 4, F, 0, 8, 8, 8, 8), X(RGBA8Uint, 4, U, 0, 8, 8, 8, 8), X(RGBA8Sint, 4, S, 0, 8, 8, 8, 8),
        X(BGRA8Unorm, 4, F, 0, 8, 8, 8, 8), X(BGRA8Unorm_sRGB, 4, F, 0, 8, 8, 8, 8), X(RGB10A2Unorm, 4, F, 0, 10, 10, 10, 2), X(BGR10A2Unorm, 4, F, 0, 10, 10, 10, 2), X(RGB10A2Uint, 4, U, 0, 10, 10, 10, 2),
        X(RG11B10Float, 4, F, 1, 11, 11, 10), X(RGB9E5Float, 4, F, 1, 9, 9, 9, 5), X(BGR10_XR, 4, F, 0, 10, 10, 10, 2), X(BGR10_XR_sRGB, 4, F, 0, 10, 10, 10, 2),
        X(RG32Uint, 8, U, 0, 32, 32), X(RG32Sint, 8, S, 0, 32, 32), X(RG32Float, 8, F, 1, 32, 32), X(RGBA16Unorm, 8, F, 0, 16, 16, 16, 16), X(RGBA16Snorm, 8, F, 0, 16, 16, 16, 16),
        X(RGBA16Uint, 8, U, 0, 16, 16, 16, 16), X(RGBA16Sint, 8, S, 0, 16, 16, 16, 16), X(RGBA16Float, 8, F, 1, 16, 16, 16, 16),
        X(RGBA32Uint, 16, U, 0, 32, 32, 32, 32), X(RGBA32Sint, 16, S, 0, 32, 32, 32, 32), X(RGBA32Float, 16, F, 1, 32, 32, 32, 32),
    };
    return v;
}
static const uint32_t W = 64, H = 64, N = W * H;
struct Case { std::string name; uint32_t bytes; std::vector<uint8_t> data; };   // data: N pixels of `bytes`; a case that reads has 16 bytes, four floats or whole numbers

static uint64_t seed; static uint32_t rnd() { seed = seed * 6364136223846793005ull + 1442695040888963407ull; return uint32_t(seed >> 33); }
static std::vector<float> inputs() {   // N * 4
    std::vector<float> v; seed = 7;
    const float special[] = {0.f, -0.f, 1.f, -1.f, 2.f, -2.f, INFINITY, -INFINITY, NAN, 1e-10f, -1e-10f, 1e-40f, 65504.f, 65519.f, 65520.f, 70000.f, 1e10f, 0.0031308f, 0.0031309f, 0.04045f, 0.5f, 5.9604645e-8f, 6.1035156e-5f, 65024.f, 64512.f, 65408.f};
    for (uint32_t i = 0; i < N * 4; ++i) {
        const uint32_t p = i / 4; float x;
        if (p < 256) x = special[(i * 7 + i / 4) % std::size(special)];
        else if (p < 1024) { const float steps[] = {255, 31, 63, 1023, 65535, 127, 15, 3, 32767}; const float s = steps[rnd() % 9]; const uint32_t k = rnd() % uint32_t(s); x = (k + 0.5f) / s; const int o = int(rnd() % 3) - 1; x = o < 0 ? nextafterf(x, 0) : o ? nextafterf(x, 2) : x; }
        else if (p < 2048) x = (rnd() % 1000001) / 1000000.f;
        else if (p < 3072) x = (int(rnd() % 3000001) - 1500000) / 1000000.f;
        else { x = ldexpf(1.f + (rnd() & 0x7fffff) / 8388608.f, int(rnd() % 34) - 17); if (rnd() & 1) x = -x; }
        v.push_back(x);
    }
    return v;
}
static NSString *const kText = @R"(
#include <metal_stdlib>
using namespace metal;
constant uint kW = 64;
#define FORMAT(T, name) \
kernel void write_##name(texture2d<T, access::write> t [[texture(0)]], device const T##4 *in [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { t.write(in[p.y * kW + p.x], p); } \
kernel void read_##name(texture2d<T> t [[texture(0)]], device T##4 *out [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { out[p.y * kW + p.x] = t.read(p); } \
fragment T##4 draw_##name(float4 p [[position]], device const T##4 *in [[buffer(0)]]) { uint2 q = uint2(p.xy); return in[q.y * kW + q.x]; }
FORMAT(float, f)
FORMAT(uint, u)
FORMAT(int, i)
kernel void writeh_f(texture2d<half, access::write> t [[texture(0)]], device const float4 *in [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { t.write(half4(in[p.y * kW + p.x]), p); }
kernel void readh_f(texture2d<half> t [[texture(0)]], device float4 *out [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { out[p.y * kW + p.x] = float4(t.read(p)); }
fragment half4 drawh_f(float4 p [[position]], device const float4 *in [[buffer(0)]]) { uint2 q = uint2(p.xy); return half4(in[q.y * kW + q.x]); }
vertex float4 all(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }
)";

static int run(const char *out, const char *only) {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; NSError *err = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:kText options:nil error:&err]; if (!lib) { printf("no shaders: %s\n", err.localizedDescription.UTF8String); return 1; }
    const std::vector<float> in = inputs(); std::vector<uint32_t> whole; seed = 11;
    for (uint32_t i = 0; i < N * 4; ++i) { const uint32_t r = rnd(); whole.push_back(i % 3 == 0 ? r & 0xff : i % 3 == 1 ? r & 0xffff : r * 2 + (i & 1)); if (i % 5 == 0) whole.back() = uint32_t(-int32_t(whole.back() & 0xffff)); }
    id<MTLBuffer> floats = [dev newBufferWithBytes:in.data() length:N * 16 options:0], wholes = [dev newBufferWithBytes:whole.data() length:N * 16 options:0], back = [dev newBufferWithLength:N * 16 options:0];
    std::map<std::string, id<MTLComputePipelineState>> kernels; std::vector<Case> cases; int refused = 0;
    auto kernel = [&](const std::string &n) { auto &k = kernels[n]; if (!k) k = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@(n.c_str())] error:nil]; return k; };
    auto keep = [&](const std::string &n, uint32_t bytes) { cases.push_back({n, bytes, std::vector<uint8_t>((uint8_t *)back.contents, (uint8_t *)back.contents + N * bytes)}); };
    for (const Format &f : formats()) {
        const char *suffix = f.kind == F ? "_f" : f.kind == U ? "_u" : "_i"; id<MTLBuffer> src = f.kind == F ? floats : wholes;
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f.f width:W height:H mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget; d.storageMode = MTLStorageModePrivate;
        auto texture = [&](NSUInteger usage) -> id<MTLTexture> { d.usage = usage; @try { return [dev newTextureWithDescriptor:d]; } @catch (NSException *) { return nil; } };
        auto copyOut = [&](id<MTLCommandBuffer> cb, id<MTLTexture> t) {
            id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
            [b copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:W * f.bytes destinationBytesPerImage:N * f.bytes]; [b endEncoding];
        };
        auto finish = [&](id<MTLCommandBuffer> cb, const std::string &n, uint32_t bytes) { [cb commit]; [cb waitUntilCompleted]; if (cb.error) { ++refused; printf("refused: %-32s %s\n", n.c_str(), cb.error.localizedDescription.UTF8String); } else keep(n, bytes); };
        for (const char *way : {"write", "writeh"}) {
            if (f.kind != F && !strcmp(way, "writeh")) continue;
            const std::string n = std::string(f.name) + " " + way; if (n.find(only) == n.npos) continue; id<MTLTexture> t = texture(MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite); id<MTLComputePipelineState> k = kernel(way + std::string(suffix));
            if (!t || !k) { ++refused; printf("refused: %s\n", n.c_str()); continue; }
            memset(back.contents, 0x55, back.length); id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            [e setComputePipelineState:k]; [e setTexture:t atIndex:0]; [e setBuffer:src offset:0 atIndex:0]; [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [e endEncoding]; copyOut(cb, t); finish(cb, n, f.bytes);
        }
        // Read: random bits, for formats of up to 16 bits every pattern in turn.
        std::vector<uint8_t> bits(N * f.bytes); seed = 13; for (uint32_t i = 0; i < N; ++i) for (uint32_t b = 0; b < f.bytes; ++b) bits[i * f.bytes + b] = f.bytes == 1 ? uint8_t(i) : uint8_t(rnd() >> 7);
        if (f.bytes == 2) for (uint32_t i = 0; i < N; ++i) { const uint16_t x = uint16_t(i * 16 + i / 256); memcpy(&bits[i * 2], &x, 2); }
        for (const char *way : {"read", "readh"}) {
            if (f.kind != F && !strcmp(way, "readh")) continue;
            const std::string n = std::string(f.name) + " " + way; if (n.find(only) == n.npos) continue; id<MTLTexture> t = texture(MTLTextureUsageShaderRead); id<MTLComputePipelineState> k = kernel(way + std::string(suffix));
            if (!t || !k) { ++refused; printf("refused: %s\n", n.c_str()); continue; }
            id<MTLBuffer> up = [dev newBufferWithBytes:bits.data() length:bits.size() options:0]; memset(back.contents, 0x55, back.length);
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
            [b copyFromBuffer:up sourceOffset:0 sourceBytesPerRow:W * f.bytes sourceBytesPerImage:N * f.bytes sourceSize:MTLSizeMake(W, H, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding];
            id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:k]; [e setTexture:t atIndex:0]; [e setBuffer:back offset:0 atIndex:0];
            [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [e endEncoding]; finish(cb, n, 16);
        }
        // Copy: from a buffer into a texture, into another one, and back: every bit has to stay. Mipmaps: the second level of the same bits.
        for (const char *way : {"copy", "mips"}) {
            const bool mips = !strcmp(way, "mips"); if (mips && f.kind != F) continue;
            const std::string n = std::string(f.name) + " " + way; if (n.find(only) == n.npos) continue;
            d.mipmapLevelCount = mips ? 2 : 1; id<MTLTexture> t = texture(MTLTextureUsageShaderRead | (mips ? MTLTextureUsageRenderTarget : 0)), u = texture(MTLTextureUsageShaderRead); d.mipmapLevelCount = 1;
            if (!t || !u) { ++refused; printf("refused: %s\n", n.c_str()); continue; }
            id<MTLBuffer> up = [dev newBufferWithBytes:bits.data() length:bits.size() options:0]; memset(back.contents, 0x55, back.length);
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
            [b copyFromBuffer:up sourceOffset:0 sourceBytesPerRow:W * f.bytes sourceBytesPerImage:N * f.bytes sourceSize:MTLSizeMake(W, H, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
            if (mips) {
                [b generateMipmapsForTexture:t];
                [b copyFromTexture:t sourceSlice:0 sourceLevel:1 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W / 2, H / 2, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:W * f.bytes / 2 destinationBytesPerImage:N * f.bytes / 4]; [b endEncoding];
            } else { [b copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toTexture:u destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding]; copyOut(cb, u); }
            const size_t had = cases.size(); finish(cb, n, f.bytes);
            if (!mips && cases.size() > had && cases.back().data != bits) { uint32_t bad = 0, first = 0; for (uint32_t i = 0; i < N; ++i) if (memcmp(&cases.back().data[i * f.bytes], &bits[i * f.bytes], f.bytes) && !bad++) first = i; printf("COPY CHANGES BITS: %-20s %u of %u pixels, first %u\n", f.name, bad, N, first); }
        }
        // Draw: as it is, and blended over a colour. The colour of the clear is a case of its own.
        const MTLClearColor clear = f.kind == F ? MTLClearColorMake(0.3, 0.6, 0.2, 0.7) : MTLClearColorMake(3, 200, 77, 1);
        for (const char *way : {"clear", "draw", "drawh", "blend", "add", "resolve"}) {
            const bool blend = !strcmp(way, "blend") || !strcmp(way, "add"), empty = !strcmp(way, "clear"), resolve = !strcmp(way, "resolve");
            if (f.kind != F && (blend || resolve || !strcmp(way, "drawh"))) continue;
            const std::string n = std::string(f.name) + " " + way; if (n.find(only) == n.npos) continue; id<MTLTexture> t = texture(MTLTextureUsageRenderTarget);
            MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [lib newFunctionWithName:@"all"];
            pd.fragmentFunction = [lib newFunctionWithName:@(((blend || empty || resolve ? "draw" : way) + std::string(suffix)).c_str())]; pd.colorAttachments[0].pixelFormat = f.f;
            if (blend) {
                pd.colorAttachments[0].blendingEnabled = YES; const bool over = !strcmp(way, "blend");
                pd.colorAttachments[0].sourceRGBBlendFactor = pd.colorAttachments[0].sourceAlphaBlendFactor = over ? MTLBlendFactorSourceAlpha : MTLBlendFactorOne;
                pd.colorAttachments[0].destinationRGBBlendFactor = pd.colorAttachments[0].destinationAlphaBlendFactor = over ? MTLBlendFactorOneMinusSourceAlpha : MTLBlendFactorOne;
            }
            id<MTLTexture> many = nil; if (resolve) { pd.rasterSampleCount = 4; d.textureType = MTLTextureType2DMultisample; d.sampleCount = 4; many = texture(MTLTextureUsageRenderTarget); d.sampleCount = 1; d.textureType = MTLTextureType2D; }
            id<MTLRenderPipelineState> p = nil; @try { p = [dev newRenderPipelineStateWithDescriptor:pd error:&err]; } @catch (NSException *) {}
            if (!t || !p || (resolve && !many)) { ++refused; printf("refused: %s\n", n.c_str()); continue; }
            memset(back.contents, 0x55, back.length); id<MTLCommandBuffer> cb = [queue commandBuffer]; MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
            rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore; rp.colorAttachments[0].clearColor = clear;
            if (resolve) { rp.colorAttachments[0].texture = many; rp.colorAttachments[0].resolveTexture = t; rp.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve; }
            id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rp];
            if (!empty) { [e setRenderPipelineState:p]; [e setFragmentBuffer:src offset:0 atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; }
            [e endEncoding]; copyOut(cb, t); finish(cb, n, f.bytes);
        }
    }
    FILE *o = fopen(out, "wb"); if (!o) return 1;
    for (auto &c : cases) { char name[48] = {0}; strncpy(name, c.name.c_str(), 47); fwrite(name, 48, 1, o); fwrite(&c.bytes, 4, 1, o); fwrite(c.data.data(), c.data.size(), 1, o); } fclose(o);
    printf("%s: %zu cases, %d refused\n", dev.name.UTF8String, cases.size(), refused); return 0;
}
static std::vector<Case> load(const char *p) {
    std::vector<Case> v; FILE *f = fopen(p, "rb"); char n[48]; uint32_t b; if (!f) { printf("no %s\n", p); exit(1); }
    while (fread(n, 48, 1, f) == 1 && fread(&b, 4, 1, f) == 1) { Case c{n, b, std::vector<uint8_t>(N * b)}; if (fread(c.data.data(), N * b, 1, f) != 1) break; v.push_back(c); } fclose(f); return v;
}
// A channel as a number that counts steps: two neighbours differ by one, also in floating point formats.
static double step(const Format &f, bool read, const uint8_t *p, uint32_t c, bool *nan) {
    *nan = false; if (read) { uint32_t w; memcpy(&w, p + 4 * c, 4); if (f.kind == U) return w; if (f.kind == S) return int32_t(w); float x; memcpy(&x, &w, 4); *nan = std::isnan(x); return (w >> 31) ? -double(w & 0x7fffffff) : double(w); }
    uint32_t at = 0; for (uint32_t i = 0; i < c; ++i) at += f.bits[i]; const uint32_t n = f.bits[c]; uint32_t w = 0; for (uint32_t i = 0; i < n; ++i) w |= uint32_t(p[(at + i) / 8] >> ((at + i) % 8) & 1) << i;
    const bool snorm = strstr(f.name, "Snorm"); if (f.kind == S || snorm) return n == 32 ? double(int32_t(w)) : double(int32_t(w << (32 - n)) >> (32 - n));
    if (f.fp && (n == 32 || n == 16)) { const uint32_t top = 1u << (n - 1), m = w & (top - 1), inf = n == 32 ? 0x7f800000u : 0x7c00u; *nan = m > inf; return w & top ? -double(m) : double(m); }
    return w;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 || (argc == 3 && strcmp(argv[1], "compare") && strcmp(argv[1], "show"))) return run(argv[1], argc > 2 ? argv[2] : "");
        const bool show = argc == 5 && !strcmp(argv[1], "show"); if (argc < 4 || (!show && strcmp(argv[1], "compare"))) { printf("formattest OUT [NAMEPART] | compare A B [STEPS] | show A B CASE\n"); return 2; }
        const auto a = load(argv[2]), b = load(argv[3]); const double least = !show && argc > 4 ? atof(argv[4]) : 0; int differ = 0, seen = 0; const std::vector<float> in = inputs();
        for (auto &x : a) {
            const Case *y = nullptr; for (auto &k : b) if (k.name == x.name) y = &k; if (!y) { if (!show) printf("%-28s only in the first\n", x.name.c_str()); continue; }
            const std::string fn = x.name.substr(0, x.name.find(' ')); const Format *f = nullptr; for (auto &k : formats()) if (fn == k.name) f = &k; if (!f) continue;
            const bool read = x.name.find(" read") != x.name.npos; const uint32_t ch = read ? 4 : uint32_t(f->bits.size()); if (show && x.name != argv[4]) continue;
            uint32_t n = 0, first = 0, shown = 0; double most = 0; ++seen;
            for (uint32_t i = 0; i < N; ++i) { double worst = 0; for (uint32_t c = 0; c < ch; ++c) { bool p, q; const double s = step(*f, read, &x.data[i * x.bytes], c, &p), t = step(*f, read, &y->data[i * x.bytes], c, &q); const double e = p && q ? 0 : p != q ? INFINITY : fabs(s - t); worst = std::max(worst, e); }
                if (worst > least) { if (!n++) first = i; most = std::max(most, worst);
                    if (show && shown++ < 24) { printf("%4u (%.9g %.9g %.9g %.9g):", i, in[4 * i], in[4 * i + 1], in[4 * i + 2], in[4 * i + 3]); for (auto *v : {&x, y}) { printf(" |"); for (uint32_t c = 0; c < ch; ++c) { bool q; const double s = step(*f, read, &v->data[i * x.bytes], c, &q); printf(q ? " nan" : " %.10g", s); } } printf("\n"); } } }
            if (n) { ++differ; if (!show) printf("%-28s %4u of %u pixels differ, most %.6g steps, first %u\n", x.name.c_str(), n, N, most, first); }
        }
        for (auto &y : b) { bool there = false; for (auto &x : a) there |= x.name == y.name; if (!there && !show) printf("%-28s only in the second\n", y.name.c_str()); }
        if (!show) printf("%d of %d cases differ\n", differ, seen); return differ != 0;
    }
}
