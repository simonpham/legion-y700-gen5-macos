// onetile: small render passes, and what they cost. A picture that fits into the graphics chip's own tile memory at once can be drawn there or straight into main memory.
// Which is faster depends on what is kept from before, how much of it is drawn over, and how often.
//
// CAREFUL: on 1 January 2027 this program stopped the whole tablet 1.2 s after its start (BACKLOG 172 (e)); on a Mac it is harmless. Not to be run on the
// tablet before that stop is understood.
//
//   onetile OUT [NAMEPART]      milliseconds and a sum of the picture for each case
//   onetile compare A B         two such files side by side: A is the rule as it is, B another way; says where the pictures differ
//
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o onetile onetile.mm && codesign -s - -f onetile
// On the tablet: ./onetile /tmp/a; NATIVE_METAL_FORCE_SYSMEM=1 ./onetile /tmp/b; NATIVE_METAL_PREFER_GMEM_1X=1 ./onetile /tmp/c
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

struct Kind { const char *name; MTLPixelFormat color; int colors; bool depth; };
static const Kind kKinds[] = {{"8 bits", MTLPixelFormatRGBA8Unorm, 1, false}, {"8 bits, depth", MTLPixelFormatRGBA8Unorm, 1, true}, {"16-bit floats", MTLPixelFormatRGBA16Float, 1, false},
                              {"depth only", MTLPixelFormatInvalid, 0, true}, {"four colours, depth", MTLPixelFormatRGBA8Unorm, 4, true}};
struct Load { const char *name; MTLLoadAction action; };
static const Load kLoads[] = {{"cleared", MTLLoadActionClear}, {"kept", MTLLoadActionLoad}, {"any", MTLLoadActionDontCare}};
// draws, how many of them side by side (1: each covers everything), part of the side that one covers, noise from a texture or a flat colour
struct Work { const char *name; int draws, side; float part; bool noise; };
static const Work kWorks[] = {{"one flat", 1, 1, 1, false}, {"one noisy", 1, 1, 1, true}, {"two noisy", 2, 1, 1, true}, {"four noisy", 4, 1, 1, true}, {"16 noisy", 16, 1, 1, true}, {"one small spot", 1, 8, 0.5f, true},
                              {"four small spots", 4, 8, 0.5f, true}, {"64 beside each other", 64, 8, 1, true}, {"64 spots", 64, 8, 0.5f, true}};
static const int kSides[] = {128, 256, 512, 1024, 2048};

static std::map<std::string, std::pair<double, std::string>> table(const char *path, std::vector<std::string> *order) {
    std::map<std::string, std::pair<double, std::string>> r; char line[400]; FILE *f = fopen(path, "r"); if (!f) return r;
    while (fgets(line, 400, f)) { char name[200], sum[40]; double ms; if (sscanf(line, "%199[^\t]\t%lf\t%39s", name, &ms, sum) == 3) { r[name] = {ms, sum}; if (order) order->push_back(name); } }
    fclose(f); return r;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc == 4 && !strcmp(argv[1], "compare")) {
        std::vector<std::string> order; auto a = table(argv[2], &order), b = table(argv[3], nullptr); int other = 0, faster = 0, slower = 0; double sa = 0, sb = 0;
        for (auto &n : order) { if (!b.count(n)) continue; const double x = a[n].first, y = b[n].first; const bool same = a[n].second == b[n].second; other += !same; sa += x, sb += y; faster += y < x * 0.93, slower += y > x * 1.07;
            if (!same || y < x * 0.93 || y > x * 1.07) printf("%-56s %8.4f %8.4f ms  %5.2fx%s\n", n.c_str(), x, y, x / y, same ? "" : "  OTHER PICTURE"); }
        printf("%zu cases: the second way faster in %d, slower in %d, another picture in %d; all together %.2f and %.2f ms\n", order.size(), faster, slower, other, sa, sb); return other != 0;
    }
    if (argc < 2) return fprintf(stderr, "onetile OUT [NAMEPART] | compare A B\n"), 2;
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; const char *part = argc > 2 ? argv[2] : ""; FILE *out = fopen(argv[1], "w"); if (!out) return perror(argv[1]), 2;
    id<MTLBuffer> noise = [d newBufferWithLength:4 << 20 options:0], back = [d newBufferWithLength:2048 * 2048 * 8 options:0]; for (int n = 0; n < 1 << 20; ++n) ((uint32_t *)noise.contents)[n] = (n + 1) * 2654435761u ^ (n * 40503u << 7);
    auto texture = [&](MTLPixelFormat f, int w, MTLTextureUsage u) { MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:w mipmapped:NO]; t.usage = u; t.storageMode = MTLStorageModePrivate; return [d newTextureWithDescriptor:t]; };
    id<MTLTexture> grain = texture(MTLPixelFormatRGBA8Unorm, 1024, MTLTextureUsageShaderRead);
    { id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromBuffer:noise sourceOffset:0 sourceBytesPerRow:4096 sourceBytesPerImage:0 sourceSize:MTLSizeMake(1024, 1024, 1) toTexture:grain destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding]; [cb commit]; [cb waitUntilCompleted]; }
    id<MTLLibrary> lib = [d newLibraryWithSource:@R"(#include <metal_stdlib>
        using namespace metal; struct V { float4 at [[position]]; float4 c [[flat]]; }; struct Q { int side; float part; int count; };
        vertex V v(uint i [[vertex_id]], uint n [[base_instance]], constant Q &q [[buffer(0)]]) { float2 p = float2((i << 1) & 2, i & 2); float2 cell = q.side == 1 ? float2(0) : float2(n * 37 % q.side, (n * 37 / q.side) % q.side);
            float2 at = q.side == 1 ? p : (cell + min(p, 1.0f) * q.part) / q.side; return {float4(at * 2 - 1, 0.9f - 0.8f * n / q.count, 1), float4(n + 1, n + 2, n + 3, 9) * 0.01f}; }
        struct F4 { float4 a [[color(0)]], b [[color(1)]], c [[color(2)]], d [[color(3)]]; };
        fragment float4 flat1(V i [[stage_in]]) { return i.c; }
        fragment float4 noise1(V i [[stage_in]], texture2d<float> t [[texture(0)]]) { return t.read(uint2(i.at.xy) & 1023) * 0.2f + i.c; }
        fragment F4 flat4(V i [[stage_in]]) { return {i.c, i.c * 2, i.c * 3, i.c * 4}; }
        fragment F4 noise4(V i [[stage_in]], texture2d<float> t [[texture(0)]]) { float4 x = t.read(uint2(i.at.xy) & 1023) * 0.2f + i.c; return {x, x.yzwx, x.zwxy, x.wxyz}; })" options:nil error:&e];
    if (!lib) return puts(e.localizedDescription.UTF8String), 2;
    MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthWriteEnabled = YES; dd.depthCompareFunction = MTLCompareFunctionLess; id<MTLDepthStencilState> nearer = [d newDepthStencilStateWithDescriptor:dd];
    int bad = 0;
    for (auto &k : kKinds) for (int noisy = 0; noisy < 2; ++noisy) {
        MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [lib newFunctionWithName:@"v"]; if (k.colors) p.fragmentFunction = [lib newFunctionWithName:k.colors == 4 ? (noisy ? @"noise4" : @"flat4") : (noisy ? @"noise1" : @"flat1")];
        for (int n = 0; n < k.colors; ++n) { auto c = p.colorAttachments[n]; c.pixelFormat = k.color; if (!k.depth) c.blendingEnabled = YES, c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne, c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOne; }
        if (k.depth) p.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float; id<MTLRenderPipelineState> adds = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!adds) return puts(e.localizedDescription.UTF8String), 2;
        for (int n = 0; n < k.colors; ++n) p.colorAttachments[n].blendingEnabled = NO; // for a pass that says nothing about what was there: its first layer must not add to that
        id<MTLRenderPipelineState> covers = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!covers) return puts(e.localizedDescription.UTF8String), 2;
        for (int side : kSides) @autoreleasepool { std::vector<id<MTLTexture>> c; for (int n = 0; n < k.colors; ++n) c.push_back(texture(k.color, side, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead)); id<MTLTexture> z = k.depth ? texture(MTLPixelFormatDepth32Float, side, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead) : nil;
            for (auto &w : kWorks) for (auto &l : kLoads) { if (w.noise != bool(noisy)) continue; char name[200]; snprintf(name, 200, "%d, %s, %s, %s", side, k.name, l.name, w.name); if (!strstr(name, part)) continue;
                if (l.action == MTLLoadActionDontCare && (w.side != 1 || w.part != 1)) continue; // what is not drawn over would be anything
                auto pass = [&](id<MTLCommandBuffer> cb, MTLLoadAction a, const Work *work) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; for (int n = 0; n < k.colors; ++n) { auto t = r.colorAttachments[n]; t.texture = c[n]; t.loadAction = a; t.storeAction = MTLStoreActionStore; t.clearColor = MTLClearColorMake(0.1, 0.2, 0.3, 0.4); }
                    if (z) r.depthAttachment.texture = z, r.depthAttachment.loadAction = a == MTLLoadActionDontCare ? MTLLoadActionClear : a, r.depthAttachment.storeAction = MTLStoreActionStore, r.depthAttachment.clearDepth = 1;
                    id<MTLRenderCommandEncoder> x = [cb renderCommandEncoderWithDescriptor:r]; if (work) { [x setRenderPipelineState:a == MTLLoadActionDontCare ? covers : adds]; if (z) [x setDepthStencilState:nearer]; struct { int side; float part; int count; } u = {work->side, work->part, work->draws}; [x setVertexBytes:&u length:12 atIndex:0]; [x setFragmentTexture:grain atIndex:0];
                        for (int n = 0; n < work->draws; ++n) [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:1 baseInstance:n]; } [x endEncoding]; };
                double best = 1e9; const int many = side <= 256 ? 32 : side <= 512 ? 16 : 6;
                for (int r = 0; r < 6; ++r) { id<MTLCommandBuffer> first = [q commandBuffer]; pass(first, MTLLoadActionClear, nullptr); [first commit]; [first waitUntilCompleted]; id<MTLCommandBuffer> cb = [q commandBuffer]; for (int n = 0; n < many; ++n) pass(cb, l.action, &w); [cb commit]; [cb waitUntilCompleted];
                    if (cb.error) { printf("%s: %s\n", name, cb.error.localizedDescription.UTF8String); ++bad; break; } best = std::min(best, (cb.GPUEndTime - cb.GPUStartTime) * 1e3 / many); }
                uint64_t sum = 1469598103934665603ull; for (int n = 0; n < k.colors + (z != nil); ++n) { id<MTLTexture> t = n < k.colors ? c[n] : z; const int row = side * (t.pixelFormat == MTLPixelFormatRGBA16Float ? 8 : 4); id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
                    [b copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(side, side, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:0]; [b endEncoding]; [cb commit]; [cb waitUntilCompleted];
                    const uint64_t *u = (const uint64_t *)back.contents; for (size_t m = 0; m < size_t(row) * side / 8; ++m) sum = (sum ^ u[m]) * 1099511628211ull; }
                fprintf(out, "%s\t%.5f\t%016llx\n", name, best, sum); fflush(out); }
        }
    }
    fclose(out); printf("%s: %d failed\n", d.name.UTF8String, bad); return bad != 0;
} }
