// tools/statetest: what a pass's fixed settings do: blending, write masks, depth, stencil, culling, kinds of primitives, sample masks, counting. Every case is a small
// picture; the results go into a file, and two files (an Apple chip's and the tablet's) are compared.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Metal -framework Foundation statetest.mm -o statetest
//   statetest OUT [NAMEPART]        statetest compare A B [TOLERANCE]        statetest show A B "CASE"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <map>
#include <string>
#include <vector>

static const uint32_t W = 32, H = 32;
struct Case { std::string name; std::vector<float> px; };   // W*H*4 numbers, or a few counted ones

static bool save(const char *file, const std::vector<Case> &all) {
    FILE *f = fopen(file, "wb"); if (!f) return false;
    for (const Case &c : all) { const uint32_t n = uint32_t(c.name.size()), m = uint32_t(c.px.size()); fwrite(&n, 4, 1, f); fwrite(c.name.data(), 1, n, f); fwrite(&m, 4, 1, f); fwrite(c.px.data(), 4, m, f); }
    return fclose(f) == 0;
}
static std::vector<Case> load(const char *file) {
    std::vector<Case> all; FILE *f = fopen(file, "rb"); uint32_t n, m; if (!f) { fprintf(stderr, "no file %s\n", file); exit(1); }
    while (fread(&n, 4, 1, f) == 1 && n < 4096) { Case c; c.name.resize(n); if (fread(c.name.data(), 1, n, f) != n || fread(&m, 4, 1, f) != 1 || m > 1u << 24) break; c.px.resize(m); if (fread(c.px.data(), 4, m, f) != m) break; all.push_back(c); }
    fclose(f); return all;
}
static bool same(float a, float b, float tol) { return a == b || (std::isnan(a) && std::isnan(b)) || fabsf(a - b) <= tol * fmaxf(1.0f, fmaxf(fabsf(a), fabsf(b))); }

static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
struct Args { float4 rect; float z0, z1; float4 colour; float point; uint kind; };
struct V { float4 p [[position]]; float4 c; float2 uv; float size [[point_size]]; };
static float4 noise(uint2 p, uint k) { uint4 s = uint4(p.x * 374761393u + p.y * 668265263u + k * 2246822519u) * uint4(1u, 3u, 7u, 13u) + uint4(11u, 97u, 131u, 7u); s ^= s >> 13; s *= 1274126177u; s ^= s >> 16; return float4(s & 1023u) / 1023.0; }
// A rectangle of two triangles; the depth goes from z0 on the left to z1 on the right.
vertex V box(uint i [[vertex_id]], constant Args &a [[buffer(0)]]) { float2 u = float2(i == 1 || i == 2 || i == 4, i == 2 || i == 4 || i == 5); V v; v.uv = u; v.p = float4(mix(a.rect.xy, a.rect.zw, u) * float2(2, -2) + float2(-1, 1), mix(a.z0, a.z1, u.x), 1); v.c = a.colour; v.size = a.point; return v; }
struct P { float4 p; };
vertex V list(uint i [[vertex_id]], uint inst [[instance_id]], uint bi [[base_instance]], uint bv [[base_vertex]], const device P *ps [[buffer(1)]], constant Args &a [[buffer(0)]]) { V v; v.p = ps[i].p; v.uv = 0; v.c = a.colour + float4(0, inst, bi, bv) * float(a.kind); v.size = a.point; return v; }
fragment float4 plain(V v [[stage_in]]) { return v.c; }
fragment float4 noisy(V v [[stage_in]], constant Args &a [[buffer(0)]]) { return noise(uint2(v.p.xy), a.kind); }
fragment float4 wide(V v [[stage_in]], constant Args &a [[buffer(0)]]) { return noise(uint2(v.p.xy), a.kind) * 3 - 1; }
struct Two { float4 a [[color(0), index(0)]]; float4 b [[color(0), index(1)]]; };
fragment Two dual(V v [[stage_in]], constant Args &a [[buffer(0)]]) { return {noise(uint2(v.p.xy), a.kind), noise(uint2(v.p.xy), a.kind + 5)}; }
fragment float4 depthOf(V v [[stage_in]]) { return float4(v.p.z, v.p.x, v.p.y, 1); }
fragment float4 facing(V v [[stage_in]], bool f [[front_facing]], uint id [[primitive_id]]) { return float4(f, id, v.p.z, 1); }
fragment float4 pointed(V v [[stage_in]], float2 at [[point_coord]]) { return float4(at, 0, 1); }
fragment float4 sampled(V v [[stage_in]], uint s [[sample_id]], uint m [[sample_mask]]) { return float4(s, m, 0, 1); }
struct M { float4 c [[color(0)]]; uint m [[sample_mask]]; };
fragment M masks(V v [[stage_in]]) { return {float4(1), uint(v.p.x) & 15u}; }
fragment float4 alpha(V v [[stage_in]]) { return float4(1, 1, 1, v.p.x / 32.0); }
struct D { float4 c [[color(0)]]; float d [[depth(any)]]; };
fragment D depthOut(V v [[stage_in]]) { return {float4(1), v.p.x / 16.0 - 0.5}; }
struct S { float4 c [[color(0)]]; uint s [[stencil]]; };
fragment S stencilOut(V v [[stage_in]]) { return {float4(1), uint(v.p.x) + uint(v.p.y) * 3u}; }
kernel void each(texture2d_ms<float> t [[texture(0)]], device float4 *o [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { float4 v = 0; for (uint i = 0; i < t.get_num_samples(); ++i) v[i] = dot(t.read(p, i), float4(1, 10, 100, 0)); o[p.y * 32 + p.x] = v; }
)";
struct Args { float rect[4]; float z0, z1, pad[2]; float colour[4]; float point; uint32_t kind; float more[2]; };

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc >= 4 && (!strcmp(argv[1], "compare") || !strcmp(argv[1], "show"))) {
            const bool show = argv[1][0] == 's'; std::map<std::string, Case> b; for (Case &c : load(argv[3])) b[c.name] = c; const float tol = !show && argc > 4 ? strtof(argv[4], nullptr) : 0; int cases = 0, bad = 0;
            for (const Case &c : load(argv[2])) {
                if (show && argc > 4 && c.name != argv[4]) continue;
                ++cases; const auto it = b.find(c.name); if (it == b.end()) { printf("%-46s only in the first\n", c.name.c_str()); ++bad; continue; }
                const std::vector<float> &x = c.px, &y = it->second.px; size_t wrong = 0, first = 0; float most = 0;
                if (x.size() != y.size()) { printf("%-46s sizes differ\n", c.name.c_str()); ++bad; continue; }
                for (size_t i = 0; i < x.size(); ++i) if (!same(x[i], y[i], tol)) { if (!wrong++) first = i; most = fmaxf(most, fabsf(x[i] - y[i])); }
                if (show) for (size_t i = 0; i < x.size() && i < W * H * 4; i += 4) { if (!same(x[i], y[i], 0) || !same(x[i + 1], y[i + 1], 0) || !same(x[i + 2], y[i + 2], 0) || !same(x[i + 3], y[i + 3], 0)) printf("%2zu,%2zu  %.7g %.7g %.7g %.7g | %.7g %.7g %.7g %.7g\n", i / 4 % W, i / 4 / W, x[i], x[i + 1], x[i + 2], x[i + 3], y[i], y[i + 1], y[i + 2], y[i + 3]); }
                else if (wrong) { ++bad; printf("%-46s %4zu of %zu numbers differ, most %.4g; at %zu,%zu.%zu %.6g | %.6g\n", c.name.c_str(), wrong, x.size(), most, first / 4 % W, first / 4 / W, first % 4, x[first], y[first]); }
            }
            printf("%d of %d cases differ\n", bad, cases); return bad != 0;
        }
        if (argc < 2) { fprintf(stderr, "statetest OUT [NAMEPART] | compare A B [TOLERANCE] | show A B CASE\n"); return 2; }
        const char *only = argc > 2 ? argv[2] : ""; id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:kSource options:nil error:&err]; if (!lib) { fprintf(stderr, "%s\n", err.localizedDescription.UTF8String); return 1; }
        std::vector<Case> all; int refused = 0;
        auto func = [&](const char *n) { return [lib newFunctionWithName:@(n)]; };
        id<MTLComputePipelineState> each = [dev newComputePipelineStateWithFunction:func("each") error:&err];
        std::map<std::string, id<MTLRenderPipelineState>> made;
        auto pipe = [&](const std::string &key, const char *vs, const char *fs, MTLPixelFormat depth, uint32_t samples, void (^more)(MTLRenderPipelineDescriptor *)) -> id<MTLRenderPipelineState> {
            const std::string k = key + "/" + vs + "/" + (fs ? fs : "") + "/" + std::to_string(depth) + "/" + std::to_string(samples); if (made[k]) return made[k];
            MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = func(vs); d.fragmentFunction = fs ? func(fs) : nil; d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float; d.rasterSampleCount = samples;
            d.depthAttachmentPixelFormat = depth; if (depth == MTLPixelFormatDepth32Float_Stencil8) d.stencilAttachmentPixelFormat = depth; if (more) more(d);
            NSError *e = nil; id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:d error:&e]; if (!p) { ++refused; printf("refused: %-40s %.120s\n", k.c_str(), e.localizedDescription.UTF8String); } return made[k] = p;
        };
        auto args = [](float x0, float y0, float x1, float y1, float z0, float z1, float r, float g, float b, float a, uint32_t kind = 0, float point = 1) { Args v{}; const float q[4] = {x0, y0, x1, y1}, c[4] = {r, g, b, a}; memcpy(v.rect, q, 16); memcpy(v.colour, c, 16); v.z0 = z0; v.z1 = z1; v.kind = kind; v.point = point; return v; };
        auto texture = [&](MTLPixelFormat f, uint32_t samples) { MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:W height:H mipmapped:NO]; d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; d.storageMode = MTLStorageModePrivate; if (samples > 1) d.textureType = MTLTextureType2DMultisample, d.sampleCount = samples; return [dev newTextureWithDescriptor:d]; };
        id<MTLBuffer> back = [dev newBufferWithLength:W * H * 16 options:0], counts = [dev newBufferWithLength:256 options:0];
        // One case: a pass with a colour target (RGBA32Float keeps every bit), maybe depth and stencil; what comes back is the colour, the depth or the stencil.
        enum What { Colour, Depth, Stencil, Samples };
        auto pass = [&](const std::string &name, What what, MTLPixelFormat depth, uint32_t samples, float clearDepth, uint32_t clearStencil, void (^draw)(id<MTLRenderCommandEncoder>)) {
            if (!strstr(name.c_str(), only)) return;
            id<MTLTexture> c = texture(MTLPixelFormatRGBA32Float, samples), z = depth ? texture(depth, samples) : nil;
            MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = c; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore; rp.colorAttachments[0].clearColor = MTLClearColorMake(0.25, 0.5, 0.75, 0.125);
            if (z) { rp.depthAttachment.texture = z; rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.storeAction = MTLStoreActionStore; rp.depthAttachment.clearDepth = clearDepth; }
            if (depth == MTLPixelFormatDepth32Float_Stencil8) { rp.stencilAttachment.texture = z; rp.stencilAttachment.loadAction = MTLLoadActionClear; rp.stencilAttachment.storeAction = MTLStoreActionStore; rp.stencilAttachment.clearStencil = clearStencil; }
            const bool half = depth == MTLPixelFormatDepth16Unorm; rp.visibilityResultBuffer = counts; memset(counts.contents, 0, counts.length); memset(back.contents, 0xee, back.length);
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rp]; draw(e); [e endEncoding];
            if (what == Samples) { id<MTLComputeCommandEncoder> k = [cb computeCommandEncoder]; [k setComputePipelineState:each]; [k setTexture:c atIndex:0]; [k setBuffer:back offset:0 atIndex:0]; [k dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [k endEncoding]; }
            else { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; const uint32_t bpp = what == Colour ? 16 : what == Stencil ? 1 : half ? 2 : 4;
                [b copyFromTexture:what == Colour ? c : z sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:W * bpp destinationBytesPerImage:W * H * bpp
                    options:depth != MTLPixelFormatDepth32Float_Stencil8 || what == Colour ? MTLBlitOptionNone : what == Depth ? MTLBlitOptionDepthFromDepthStencil : MTLBlitOptionStencilFromDepthStencil]; [b endEncoding]; }
            [cb commit]; [cb waitUntilCompleted]; Case r; r.name = name; if (cb.error) { printf("%s: the job failed: %s\n", name.c_str(), cb.error.localizedDescription.UTF8String); r.px = {-12345}; all.push_back(r); return; }
            const float *f = (const float *)back.contents; const uint8_t *u = (const uint8_t *)back.contents; r.px.resize(W * H * 4 + 32);
            for (uint32_t i = 0; i < W * H; ++i) { if (what == Colour || what == Samples) memcpy(&r.px[i * 4], f + i * 4, 16); else r.px[i * 4] = what == Stencil ? float(u[i]) : half ? ((const uint16_t *)f)[i] / 65535.0f : f[i]; }
            for (int i = 0; i < 32; ++i) r.px[W * H * 4 + i] = float(((const uint64_t *)counts.contents)[i]);
            all.push_back(r);
        };
        const Args full = args(0, 0, 1, 1, 0.5, 0.5, 1, 1, 1, 1); auto put = [](id<MTLRenderCommandEncoder> e, const Args &a) { [e setVertexBytes:&a length:sizeof a atIndex:0]; [e setFragmentBytes:&a length:sizeof a atIndex:0]; };
        auto box = [&](id<MTLRenderCommandEncoder> e, const Args &a) { put(e, a); [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6]; };

        // Blending: every factor on either side, alpha with another pair of factors; the target holds other noise. Two sources for the four factors that need them.
        const char *factors[] = {"0", "1", "sc", "1-sc", "sa", "1-sa", "dc", "1-dc", "da", "1-da", "sa-sat", "bc", "1-bc", "ba", "1-ba", "s1c", "1-s1c", "s1a", "1-s1a"}; const char *ops[] = {"add", "sub", "rsub", "min", "max"};
        for (int s = 0; s < 19; ++s) for (int d = 0; d < 19; ++d) for (int op = 0; op < 5; ++op) {
            if (op && (s * 19 + d) % 7) continue;
            const bool two = s >= 15 || d >= 15; const std::string name = std::string("blend ") + ops[op] + " " + factors[s] + " " + factors[d];
            if (!strstr(name.c_str(), only)) continue;
            id<MTLRenderPipelineState> under = pipe("", "box", "wide", MTLPixelFormatInvalid, 1, nil), p = pipe(name, "box", two ? "dual" : "noisy", MTLPixelFormatInvalid, 1, ^(MTLRenderPipelineDescriptor *q) {
                MTLRenderPipelineColorAttachmentDescriptor *c = q.colorAttachments[0]; c.blendingEnabled = YES; c.rgbBlendOperation = MTLBlendOperation(op); c.alphaBlendOperation = MTLBlendOperation((op + 1) % 5);
                c.sourceRGBBlendFactor = MTLBlendFactor(s); c.destinationRGBBlendFactor = MTLBlendFactor(d); c.sourceAlphaBlendFactor = MTLBlendFactor(d); c.destinationAlphaBlendFactor = MTLBlendFactor(s); });
            if (under && p) pass(name, Colour, MTLPixelFormatInvalid, 1, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:under]; box(e, args(0, 0, 1, 1, 0.5, 0.5, 1, 1, 1, 1, 9)); [e setRenderPipelineState:p]; [e setBlendColorRed:0.3 green:0.6 blue:1.5 alpha:-0.25]; box(e, args(0, 0, 1, 1, 0.5, 0.5, 1, 1, 1, 1, 2)); });
        }
        for (int m = 0; m < 16; ++m) for (int blend = 0; blend < 2; ++blend) { id<MTLRenderPipelineState> p = pipe("mask" + std::to_string(m * 2 + blend), "box", "noisy", MTLPixelFormatInvalid, 1, ^(MTLRenderPipelineDescriptor *q) { q.colorAttachments[0].writeMask = MTLColorWriteMask(m); if (blend) { q.colorAttachments[0].blendingEnabled = YES; q.colorAttachments[0].destinationRGBBlendFactor = q.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOne; } });
            pass("mask " + std::to_string(m) + (blend ? " blended" : ""), Colour, MTLPixelFormatInvalid, 1, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:p]; box(e, full); }); }

        // Depth: every comparison in both depth formats and with stencil (0.4 is a whole number of 16 bit steps, 0.5 lies between two), with equal values, slopes, bias and values outside of 0 to 1.
        const char *cmps[] = {"never", "less", "equal", "lessequal", "greater", "notequal", "greaterequal", "always"}; const struct { const char *n; MTLPixelFormat f; } depths[] = {{"z32", MTLPixelFormatDepth32Float}, {"z16", MTLPixelFormatDepth16Unorm}, {"z32s8", MTLPixelFormatDepth32Float_Stencil8}};
        auto state = [&](MTLCompareFunction c, bool write, MTLStencilDescriptor *front, MTLStencilDescriptor *behind) { MTLDepthStencilDescriptor *d = [MTLDepthStencilDescriptor new]; d.depthCompareFunction = c; d.depthWriteEnabled = write; d.frontFaceStencil = front; d.backFaceStencil = behind; return [dev newDepthStencilStateWithDescriptor:d]; };
        for (const auto &z : depths) {
            id<MTLRenderPipelineState> p = pipe("z", "box", "depthOf", z.f, 1, nil), out = pipe("zout", "box", "depthOut", z.f, 1, nil); id<MTLDepthStencilState> always = state(MTLCompareFunctionAlways, true, nil, nil);
            for (int c = 0; c < 8; ++c) for (int write = 0; write < 2; ++write) for (const What w : {Colour, Depth}) {
                id<MTLDepthStencilState> t = state(MTLCompareFunction(c), write, nil, nil);
                pass(std::string("depth ") + z.n + " " + cmps[c] + (write ? " write" : "") + (w == Depth ? " z" : ""), w, z.f, 1, 0.4, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:p]; [e setDepthStencilState:always]; box(e, args(0.25, 0, 0.75, 1, 0.2, 0.8, 0, 0, 0, 0)); [e setDepthStencilState:t];
                    [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:0]; box(e, args(0, 0, 1, 0.5, 0.4, 0.4, 0, 0, 0, 0)); [e setVisibilityResultMode:MTLVisibilityResultModeBoolean offset:8]; box(e, args(0, 0.5, 1, 1, 0.9, 0.1, 0, 0, 0, 0)); [e setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0]; });
            }
            const float biases[][3] = {{0, 0, 0}, {1, 0, 0}, {-1, 0, 0}, {100, 0, 0}, {0, 1, 0}, {0, -2.5, 0}, {1000, 3, 0.01}, {-1000, -3, -0.01}, {4096, 0, 0.0001}, {1e6, 0, 0}};
            for (const auto &b : biases) for (const int slope : {0, 1}) { char n[96]; snprintf(n, sizeof n, "bias %s %g %g %g%s", z.n, b[0], b[1], b[2], slope ? " slope" : ""); const float b0 = b[0], b1 = b[1], b2 = b[2];
                pass(n, Depth, z.f, 1, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:p]; [e setDepthStencilState:always]; [e setDepthBias:b0 slopeScale:b1 clamp:b2]; box(e, args(0, 0, 1, 1, slope ? 0.1 : 0.3, slope ? 0.7 : 0.3, 0, 0, 0, 0)); }); }
            for (const int clamp : {0, 1}) for (const What w : {Colour, Depth}) for (const int from : {0, 1, 2}) pass(std::string(clamp ? "clamp " : "clip ") + z.n + (from == 2 ? " from the program" : from ? " range 0.2 to 0.6" : "") + (w == Depth ? " z" : ""), w, z.f, 1, 0.5, 0, ^(id<MTLRenderCommandEncoder> e) {
                [e setRenderPipelineState:from == 2 ? out : p]; [e setDepthStencilState:always]; [e setDepthClipMode:clamp ? MTLDepthClipModeClamp : MTLDepthClipModeClip]; if (from == 1) [e setViewport:MTLViewport{0, 0, double(W), double(H), 0.2, 0.6}]; box(e, args(0, 0, 1, 1, -0.5, 1.5, 0, 0, 0, 0)); });
            pass(std::string("depth ") + z.n + " range turned round z", Depth, z.f, 1, 0.5, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:p]; [e setDepthStencilState:always]; [e setViewport:MTLViewport{0, 0, double(W), double(H), 1, 0}]; box(e, args(0, 0, 1, 1, 0, 1, 0, 0, 0, 0)); });
        }

        // Stencil: every comparison, every operation in every place, masks, both sides of a triangle with rules and references of their own, and a program's own number.
        auto stencil = [](MTLCompareFunction c, MTLStencilOperation fail, MTLStencilOperation zfail, MTLStencilOperation ok, uint32_t r, uint32_t w) { MTLStencilDescriptor *d = [MTLStencilDescriptor new]; d.stencilCompareFunction = c; d.stencilFailureOperation = fail; d.depthFailureOperation = zfail; d.depthStencilPassOperation = ok; d.readMask = r; d.writeMask = w; return d; };
        const char *sops[] = {"keep", "zero", "replace", "inc", "dec", "invert", "incwrap", "decwrap"}; const MTLPixelFormat ds = MTLPixelFormatDepth32Float_Stencil8; id<MTLRenderPipelineState> sp = pipe("s", "box", "plain", ds, 1, nil), so = pipe("sout", "box", "stencilOut", ds, 1, nil);
        for (int c = 0; c < 8; ++c) for (int o = 0; o < 8; ++o) for (const uint32_t start : {0u, 1u, 7u, 255u}) for (const What w : {Colour, Stencil}) {
            if (w == Colour && (o || start != 7)) continue;
            const MTLStencilOperation a = MTLStencilOperation(o), b = MTLStencilOperation((o + 3) % 8), d = MTLStencilOperation((o + 5) % 8);
            id<MTLDepthStencilState> t = state(MTLCompareFunctionLess, false, stencil(MTLCompareFunction(c), a, b, d, 0xff, 0xff), stencil(MTLCompareFunction((c + 1) % 8), d, a, b, 0x0f, 0x3c));
            pass(std::string("stencil ") + cmps[c] + " " + sops[o] + " " + std::to_string(start) + (w == Stencil ? " s" : ""), w, ds, 1, 0.5, start, ^(id<MTLRenderCommandEncoder> e) {
                [e setRenderPipelineState:sp]; [e setDepthStencilState:t]; [e setCullMode:MTLCullModeNone]; [e setStencilFrontReferenceValue:7 backReferenceValue:0xa1];
                box(e, args(0, 0, 0.5, 0.7, 0.2, 0.8, 1, 0, 0, 1)); box(e, args(1, 0.2, 0.5, 1, 0.2, 0.8, 0, 1, 0, 1)); box(e, args(0.2, 0.1, 0.9, 0.9, 0.2, 0.8, 0, 0, 1, 1)); }); }
        for (const uint32_t mask : {0xffu, 0x55u, 0u}) pass("stencil from the program, mask " + std::to_string(mask), Stencil, ds, 1, 0.5, 0xa0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:so]; [e setDepthStencilState:state(MTLCompareFunctionAlways, false, stencil(MTLCompareFunctionAlways, MTLStencilOperationKeep, MTLStencilOperationKeep, MTLStencilOperationReplace, 0xff, mask), nil)]; [e setStencilReferenceValue:3]; box(e, full); });

        // Which side of a triangle is drawn, how primitives are put together, instances and offsets, areas.
        std::vector<float> pts; uint32_t s = 7; for (int i = 0; i < 64; ++i) { float v[4]; for (float &x : v) { s = s * 1664525u + 1013904223u; x = float(s >> 16 & 1023) / 1023.0f; } pts.insert(pts.end(), {v[0] * 2.2f - 1.1f, v[1] * 2.2f - 1.1f, v[2], i % 5 == 4 ? 0.5f + v[3] : 1.0f}); }
        id<MTLBuffer> pb = [dev newBufferWithBytes:pts.data() length:pts.size() * 4 options:0]; const uint16_t idx16[] = {0, 1, 2, 3, 0xffff, 4, 5, 6, 7, 8, 0xffff, 0xffff, 9, 10, 0xffff, 11, 12, 13, 14, 15, 0xffff, 16, 17, 18}; uint32_t idx32[24]; for (int i = 0; i < 24; ++i) idx32[i] = idx16[i] == 0xffff ? 0xffffffffu : idx16[i];
        id<MTLBuffer> i16 = [dev newBufferWithBytes:idx16 length:sizeof idx16 options:0], i32 = [dev newBufferWithBytes:idx32 length:sizeof idx32 options:0]; id<MTLRenderPipelineState> pf = pipe("f", "list", "facing", MTLPixelFormatInvalid, 1, nil), pp = pipe("p", "list", "plain", MTLPixelFormatInvalid, 1, nil), pc = pipe("pc", "list", "pointed", MTLPixelFormatInvalid, 1, nil);
        const char *kinds[] = {"points", "lines", "line strip", "triangles", "triangle strip"};
        for (int k = 0; k < 5; ++k) for (int cull = 0; cull < 3; ++cull) for (int wind = 0; wind < 2; ++wind) for (int fill = 0; fill < 2; ++fill) { if (k < 3 && (cull || wind || fill)) continue;
            auto common = ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:pf]; [e setCullMode:MTLCullMode(cull)]; [e setFrontFacingWinding:MTLWinding(wind)]; [e setTriangleFillMode:MTLTriangleFillMode(fill)]; put(e, args(0, 0, 1, 1, 0, 0, 1, 0, 0, 1)); [e setVertexBuffer:pb offset:0 atIndex:1]; };
            const std::string n = std::string(kinds[k]) + (cull == 1 ? " cull front" : cull == 2 ? " cull back" : "") + (wind ? " ccw" : "") + (fill ? " as lines" : "");
            pass("draw " + n, Colour, MTLPixelFormatInvalid, 1, 0, 0, ^(id<MTLRenderCommandEncoder> e) { common(e); [e drawPrimitives:MTLPrimitiveType(k) vertexStart:3 vertexCount:13]; });
            pass("draw 16 bit " + n, Colour, MTLPixelFormatInvalid, 1, 0, 0, ^(id<MTLRenderCommandEncoder> e) { common(e); [e drawIndexedPrimitives:MTLPrimitiveType(k) indexCount:24 indexType:MTLIndexTypeUInt16 indexBuffer:i16 indexBufferOffset:0]; });
            pass("draw 32 bit " + n, Colour, MTLPixelFormatInvalid, 1, 0, 0, ^(id<MTLRenderCommandEncoder> e) { common(e); [e drawIndexedPrimitives:MTLPrimitiveType(k) indexCount:20 indexType:MTLIndexTypeUInt32 indexBuffer:i32 indexBufferOffset:4]; }); }
        const uint32_t direct[4] = {3, 2, 6, 5}, indexed[5] = {3, 2, 1, 4, 9}; id<MTLBuffer> ind = [dev newBufferWithBytes:direct length:16 options:0], indi = [dev newBufferWithBytes:indexed length:20 options:0];
        for (int way = 0; way < 4; ++way) for (int fid = 0; fid < 2; ++fid) pass(std::string("offsets ") + (way & 1 ? "indexed" : "plain") + (way & 2 ? " indirect" : "") + (fid ? " blended" : ""), Colour, MTLPixelFormatInvalid, 1, 0, 0, ^(id<MTLRenderCommandEncoder> e) {
            [e setRenderPipelineState:fid ? pipe("off", "list", "plain", MTLPixelFormatInvalid, 1, ^(MTLRenderPipelineDescriptor *q) { q.colorAttachments[0].blendingEnabled = YES; q.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOne; }) : pp]; put(e, args(0, 0, 1, 1, 0, 0, 1, 0, 0, 1, 1)); [e setVertexBuffer:pb offset:0 atIndex:1];
            if (way == 0) [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:6 vertexCount:3 instanceCount:2 baseInstance:5]; if (way == 1) [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3 indexType:MTLIndexTypeUInt16 indexBuffer:i16 indexBufferOffset:2 instanceCount:2 baseVertex:4 baseInstance:9];
            if (way == 2) [e drawPrimitives:MTLPrimitiveTypeTriangle indirectBuffer:ind indirectBufferOffset:0]; if (way == 3) [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexType:MTLIndexTypeUInt16 indexBuffer:i16 indexBufferOffset:0 indirectBuffer:indi indirectBufferOffset:0]; });
        for (const float size : {1.0f, 2.0f, 3.5f, 8.0f, 40.0f}) for (int c = 0; c < 2; ++c) pass("points of " + std::to_string(size).substr(0, 4) + (c ? " inside" : ""), Colour, MTLPixelFormatInvalid, 1, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:c ? pc : pp]; put(e, args(0, 0, 1, 1, 0, 0, 1, 0.5, 0, 1, 0, size)); [e setVertexBuffer:pb offset:0 atIndex:1]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:6]; });
        static const double ports[][4] = {{0, 0, 32, 32}, {4, 6, 20, 10}, {-8, -8, 48, 48}, {3.5, 2.25, 17.75, 20.5}, {0, 32, 32, -32}, {30, 30, 40, 40}}; static const NSUInteger cuts[][4] = {{0, 0, 32, 32}, {5, 7, 9, 3}, {31, 31, 1, 1}, {0, 0, 1, 32}};
        for (int v = 0; v < 6; ++v) for (int c = 0; c < 4; ++c) pass("area " + std::to_string(v) + " cut " + std::to_string(c), Colour, MTLPixelFormatInvalid, 1, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:pf]; [e setCullMode:MTLCullModeFront]; [e setViewport:MTLViewport{ports[v][0], ports[v][1], ports[v][2], ports[v][3], 0, 1}]; [e setScissorRect:MTLScissorRect{cuts[c][0], cuts[c][1], cuts[c][2], cuts[c][3]}];
            put(e, full); [e setVertexBuffer:pb offset:0 atIndex:1]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:48]; });

        // Four samples: which ones a triangle covers, masks from the program, alpha as coverage, a program for each sample, resolves of depth are tested elsewhere.
        for (const uint32_t n : {2u, 4u}) { if (![dev supportsTextureSampleCount:n]) continue; const std::string t = std::to_string(n) + " samples "; id<MTLRenderPipelineState> a = pipe("ms", "list", "plain", MTLPixelFormatInvalid, n, nil), b = pipe("ms", "box", "sampled", MTLPixelFormatInvalid, n, nil), m = pipe("ms", "box", "masks", MTLPixelFormatInvalid, n, nil),
                k = pipe("msc", "box", "alpha", MTLPixelFormatInvalid, n, ^(MTLRenderPipelineDescriptor *q) { q.alphaToCoverageEnabled = YES; }), o = pipe("mso", "box", "alpha", MTLPixelFormatInvalid, n, ^(MTLRenderPipelineDescriptor *q) { q.alphaToOneEnabled = YES; q.colorAttachments[0].blendingEnabled = YES; q.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha; });
            pass(t + "covered", Samples, MTLPixelFormatInvalid, n, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:a]; [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:0]; put(e, full); [e setVertexBuffer:pb offset:0 atIndex:1]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:9]; });
            for (int kind = 0; kind < 5; ++kind) pass(t + "covered by " + kinds[kind], Samples, MTLPixelFormatInvalid, n, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:a]; put(e, args(0, 0, 1, 1, 0, 0, 1, 1, 1, 1, 0, 3)); [e setVertexBuffer:pb offset:0 atIndex:1]; [e drawPrimitives:MTLPrimitiveType(kind) vertexStart:0 vertexCount:7]; });
            pass(t + "one by one", Samples, MTLPixelFormatInvalid, n, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:b]; box(e, args(0.1, 0.1, 0.83, 0.77, 0, 0, 1, 1, 1, 1)); });
            pass(t + "mask from the program", Samples, MTLPixelFormatInvalid, n, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:m]; [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:0]; box(e, full); });
            pass(t + "alpha as coverage", Samples, MTLPixelFormatInvalid, n, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:k]; [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:0]; box(e, full); });
            pass(t + "alpha as one", Samples, MTLPixelFormatInvalid, n, 0, 0, ^(id<MTLRenderCommandEncoder> e) { [e setRenderPipelineState:o]; box(e, full); });
            if (strstr((t + "places").c_str(), only)) { MTLSamplePosition q[8]; [dev getDefaultSamplePositions:q count:n]; Case r; r.name = t + "places"; for (uint32_t i = 0; i < n; ++i) { r.px.push_back(q[i].x); r.px.push_back(q[i].y); } all.push_back(r); } }
        const bool good = save(argv[1], all); printf("%s: %zu cases, %d refused%s\n", dev.name.UTF8String, all.size(), refused, good ? "" : ", NOT SAVED"); return !good;
    }
}
