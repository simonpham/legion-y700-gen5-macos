// depthtest [CASES] [FIRST]: random scenes with everything that can confuse the chip's early depth check: slanted shapes, every compare function, with
// and without depth writes, stencil, blending, colour masks, shaders that throw pixels away, that write their own depth or their own sample mask, alpha
// to coverage; 1, 2 or 4 samples; a second pass that goes on with the depths; depths averaged into another picture that a third pass goes on with.
// One line a case: a sum over the finished colours and depths. The early check may only make a scene faster, never different: two runs, with and without
// it, must print the same lines (tools/live/depthtest.sh).
//
// xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o depthtest depthtest.mm
#import <Metal/Metal.h>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <vector>

static NSString *const kShaders = @R"(
#include <metal_stdlib>
using namespace metal;
struct Shape { float4 corner[4]; float4 colour; float pattern; };
struct Out { float4 at [[position]]; float4 colour; float2 uv; float pattern [[flat]]; };
vertex Out shape_vertex(uint v [[vertex_id]], constant Shape &s [[buffer(0)]]) {
    const uint c = v < 3 ? v : (v == 3 ? 2 : v == 4 ? 1 : 3);
    return { s.corner[c], s.colour, float2(c & 1, c >> 1), s.pattern };
}
fragment float4 solid(Out in [[stage_in]]) { return in.colour * (0.6 + 0.4 * in.uv.x); }
fragment float4 thrown(Out in [[stage_in]]) { if (fract(in.uv.x * in.pattern) < 0.4) discard_fragment(); return in.colour; }
struct WithDepth { float4 colour [[color(0)]]; float depth [[depth(any)]]; };
fragment WithDepth own_depth(Out in [[stage_in]]) { return { in.colour, saturate(in.at.z * 0.5 + 0.25 * in.uv.y) }; }
struct WithMask { float4 colour [[color(0)]]; uint mask [[sample_mask]]; };
fragment WithMask own_mask(Out in [[stage_in]]) { return { in.colour, fract(in.uv.y * in.pattern) < 0.5 ? 0x5u : 0xfu }; }
fragment float4 faded(Out in [[stage_in]]) { return float4(in.colour.rgb, in.uv.x); }
fragment void only_depth(Out in [[stage_in]]) {}
struct Seen { float4 at [[position]]; };
vertex Seen whole(uint v [[vertex_id]]) { return { float4(float2((v << 1) & 2, v & 2) * 2 - 1, 0, 1) }; }
fragment float4 show_depth(Seen in [[stage_in]], depth2d<float> d [[texture(0)]]) { const float z = d.read(uint2(in.at.xy)); return float4(z, fract(z * 255), fract(z * 65025), 1); }
fragment float4 show_depths(Seen in [[stage_in]], depth2d_ms<float> d [[texture(0)]], constant uint &n [[buffer(0)]]) {
    float sum = 0, mixed = 0; for (uint i = 0; i < n; ++i) { const float z = d.read(uint2(in.at.xy), i); sum += z / n; mixed += z * (i + 1) * 0.1; }
    return float4(sum, fract(sum * 255), fract(mixed * 255), 1);
}
)";
struct Shape { float corner[4][4], colour[4], pattern, pad[3]; };

static uint64_t gState;
static uint32_t any(uint32_t n) { gState ^= gState << 13; gState ^= gState >> 7; gState ^= gState << 17; return uint32_t((gState >> 20) % n); }
static float part() { return any(1u << 16) / 65535.0f; }

int main(int count, char **words)
{
    @autoreleasepool {
        const unsigned cases = count > 1 ? atoi(words[1]) : 200, first = count > 2 ? atoi(words[2]) : 0;
        id<MTLDevice> device = MTLCreateSystemDefaultDevice(); NSError *error = nil;
        for (id<MTLDevice> d in MTLCopyAllDevices()) if ([d.name isEqualToString:@"Apple M3"]) device = d;   // the tablet's driver, also in port/experiments/opengl-rig
        id<MTLLibrary> library = [device newLibraryWithSource:kShaders options:nil error:&error];
        if (!library) return printf("no shaders: %s\n", error.localizedDescription.UTF8String), 1;
        id<MTLCommandQueue> queue = [device newCommandQueue];
        std::map<uint32_t, id<MTLRenderPipelineState>> pipelines;
        enum Kind { Solid, Blend, PartOfColour, OnlyDepth, Thrown, OwnDepth, OwnMask, Coverage, kKinds };
        static const char *const kNames[] = {"solid", "blend", "part", "depth", "thrown", "own-z", "own-mask", "coverage"};
        auto pipeline = [&](unsigned kind, unsigned samples, bool stencil) {
            const uint32_t key = kind | samples << 8 | (stencil ? 1u << 16 : 0); auto it = pipelines.find(key); if (it != pipelines.end()) return it->second;
            static NSString *const kFragments[] = {@"solid", @"solid", @"solid", @"only_depth", @"thrown", @"own_depth", @"own_mask", @"faded"};
            MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [library newFunctionWithName:@"shape_vertex"];
            d.fragmentFunction = kind == OnlyDepth ? nil : [library newFunctionWithName:kFragments[kind]]; d.rasterSampleCount = samples;
            auto c = d.colorAttachments[0]; c.pixelFormat = MTLPixelFormatRGBA8Unorm;
            if (kind == Blend) { c.blendingEnabled = YES; c.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha; c.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha; }
            if (kind == PartOfColour) c.writeMask = MTLColorWriteMaskRed | MTLColorWriteMaskBlue;
            d.alphaToCoverageEnabled = kind == Coverage;
            d.depthAttachmentPixelFormat = stencil ? MTLPixelFormatDepth32Float_Stencil8 : MTLPixelFormatDepth32Float; if (stencil) d.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
            NSError *why = nil; id<MTLRenderPipelineState> p = [device newRenderPipelineStateWithDescriptor:d error:&why];
            if (!p) { printf("no pipeline %s, %u samples: %s\n", kNames[kind], samples, why.localizedDescription.UTF8String); exit(1); }
            return pipelines[key] = p; };
        auto show = [&](unsigned samples) {
            const uint32_t key = 1u << 20 | samples; auto it = pipelines.find(key); if (it != pipelines.end()) return it->second;
            MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [library newFunctionWithName:@"whole"];
            d.fragmentFunction = [library newFunctionWithName:samples > 1 ? @"show_depths" : @"show_depth"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
            return pipelines[key] = [device newRenderPipelineStateWithDescriptor:d error:nil]; };

        static const unsigned kSizes[][2] = {{3040, 1904}, {2048, 1536}, {1904, 3040}, {1920, 1080}, {1000, 700}};
        id<MTLBuffer> back = [device newBufferWithLength:3040 * 3040 * 4 options:MTLResourceStorageModeShared];
        for (unsigned n = first; n < first + cases; ++n) @autoreleasepool {
            gState = 0x9e3779b97f4a7c15ull * (n + 1); for (int i = 0; i < 8; ++i) any(2);
            const unsigned *size = kSizes[any(5)], w = size[0], h = size[1], samples = 1u << any(3); const bool stencil = any(3) == 0, reversed = any(3) == 0;
            // once 1, once more: 0 one pass; 1 a second pass goes on with the depths; 2 the depths go into another picture (that a pass has drawn before) and a pass with one sample goes on with that
            const unsigned story = any(3);
            const MTLPixelFormat df = stencil ? MTLPixelFormatDepth32Float_Stencil8 : MTLPixelFormatDepth32Float;
            auto target = [&](MTLPixelFormat f, unsigned s) { MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];
                t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModePrivate; if (s > 1) { t.textureType = MTLTextureType2DMultisample; t.sampleCount = s; }
                return [device newTextureWithDescriptor:t]; };
            id<MTLTexture> depth = target(df, samples), colour = target(MTLPixelFormatRGBA8Unorm, samples), result = samples > 1 ? target(MTLPixelFormatRGBA8Unorm, 1) : colour;
            id<MTLTexture> depth1 = story == 2 && samples > 1 ? target(df, 1) : nil, seen = target(MTLPixelFormatRGBA8Unorm, 1);
            char what[200]; int used = 0; what[0] = 0;
            auto pass = [&](id<MTLCommandBuffer> work, id<MTLTexture> c, id<MTLTexture> z, bool clear, id<MTLTexture> zTo, unsigned draws) {
                const unsigned s = unsigned(z.sampleCount); MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new];
                p.colorAttachments[0].texture = c; p.colorAttachments[0].loadAction = clear ? MTLLoadActionClear : MTLLoadActionLoad; p.colorAttachments[0].clearColor = MTLClearColorMake(0.1, 0.2, 0.3, 1);
                p.colorAttachments[0].storeAction = s > 1 ? MTLStoreActionStoreAndMultisampleResolve : MTLStoreActionStore; if (s > 1) p.colorAttachments[0].resolveTexture = result;
                p.depthAttachment.texture = z; p.depthAttachment.loadAction = clear ? MTLLoadActionClear : MTLLoadActionLoad; p.depthAttachment.clearDepth = reversed ? 0 : 1; p.depthAttachment.storeAction = MTLStoreActionStore;
                if (zTo) { p.depthAttachment.storeAction = MTLStoreActionStoreAndMultisampleResolve; p.depthAttachment.resolveTexture = zTo; p.depthAttachment.depthResolveFilter = MTLMultisampleDepthResolveFilterSample0; }
                if (stencil) { p.stencilAttachment.texture = z; p.stencilAttachment.loadAction = clear ? MTLLoadActionClear : MTLLoadActionLoad; p.stencilAttachment.clearStencil = 3; p.stencilAttachment.storeAction = MTLStoreActionStore; }
                id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:p];
                for (unsigned i = 0; i < draws; ++i) {
                    const unsigned kind = any(2) ? Solid : any(kKinds); Shape o{}; const float x = part() * 2.4f - 1.2f, y = part() * 2.4f - 1.2f, r = 0.1f + part() * (any(4) ? 0.5f : 1.6f), z0 = part(), tilt = any(3) ? (part() - 0.5f) * 0.6f : 0;
                    for (int k = 0; k < 4; ++k) { const float cx = x + r * ((k & 1 ? 1 : -1) + (part() - 0.5f) * 0.7f), cy = y + r * ((k >> 1 ? 1 : -1) + (part() - 0.5f) * 0.7f);
                        o.corner[k][0] = cx; o.corner[k][1] = cy; o.corner[k][2] = std::min(1.0f, std::max(0.0f, z0 + tilt * (k & 1 ? 1 : -1) + tilt * 0.5f * (k >> 1 ? 1 : -1))); o.corner[k][3] = 1; }
                    for (float &c4 : o.colour) c4 = part(); o.colour[3] = 0.2f + 0.7f * o.colour[3]; o.pattern = 2 + any(40);
                    MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new];
                    static const MTLCompareFunction kAll[] = {MTLCompareFunctionLess, MTLCompareFunctionLessEqual, MTLCompareFunctionGreater, MTLCompareFunctionGreaterEqual, MTLCompareFunctionEqual,
                        MTLCompareFunctionAlways, MTLCompareFunctionNever, MTLCompareFunctionNotEqual};
                    dd.depthCompareFunction = any(12) ? (reversed ? kAll[2 + any(2)] : kAll[any(2)]) : kAll[any(8)]; dd.depthWriteEnabled = any(5) != 0;
                    if (stencil && any(2)) { MTLStencilDescriptor *sd = [MTLStencilDescriptor new]; sd.stencilCompareFunction = any(2) ? MTLCompareFunctionAlways : kAll[any(8)];
                        sd.stencilFailureOperation = MTLStencilOperation(any(8)); sd.depthFailureOperation = MTLStencilOperation(any(8)); sd.depthStencilPassOperation = MTLStencilOperation(any(8)); dd.frontFaceStencil = dd.backFaceStencil = sd; }
                    [e setRenderPipelineState:pipeline(kind, s, stencil)]; [e setDepthStencilState:[device newDepthStencilStateWithDescriptor:dd]]; if (stencil) [e setStencilReferenceValue:any(8)];
                    if (!any(6)) [e setScissorRect:MTLScissorRect{any(w / 2), any(h / 2), 1 + any(w / 2), 1 + any(h / 2)}]; else [e setScissorRect:MTLScissorRect{0, 0, w, h}];
                    [e setVertexBytes:&o length:sizeof o atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
                    if (kind != Solid && used < 120) used += snprintf(what + used, sizeof what - used, " %s", kNames[kind]);
                }
                [e endEncoding]; };
            const unsigned draws = 4 + any(any(3) ? 20 : 90); id<MTLCommandBuffer> work = [queue commandBuffer];
            if (depth1) { pass(work, result, depth1, true, nil, 6 + any(10)); pass(work, colour, depth, true, depth1, draws); pass(work, result, depth1, false, nil, 6 + any(10)); }
            else { pass(work, colour, depth, true, nil, draws); if (story == 1) pass(work, colour, depth, false, nil, 4 + any(20)); }
            id<MTLTexture> look = depth1 ?: depth;
            { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new]; p.colorAttachments[0].texture = seen; p.colorAttachments[0].loadAction = MTLLoadActionDontCare; p.colorAttachments[0].storeAction = MTLStoreActionStore;
              id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:p]; const uint32_t s = uint32_t(look.sampleCount); [e setRenderPipelineState:show(s)]; [e setFragmentTexture:look atIndex:0];
              [e setFragmentBytes:&s length:4 atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; }
            [work commit]; [work waitUntilCompleted];
            uint32_t sums[2];
            for (int i = 0; i < 2; ++i) {
                id<MTLCommandBuffer> copy = [queue commandBuffer]; id<MTLBlitCommandEncoder> b = [copy blitCommandEncoder];
                [b copyFromTexture:i ? seen : result sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:w * 4 destinationBytesPerImage:w * h * 4];
                [b endEncoding]; [copy commit]; [copy waitUntilCompleted];
                if (const char *to = getenv("DEPTHTEST_SAVE")) if (cases == 1) { char name[300]; snprintf(name, sizeof name, "%s-%s.rgba", to, i ? "depth" : "colour"); if (FILE *f = fopen(name, "wb")) { fwrite(back.contents, 1, w * h * 4, f); fclose(f); } }
                uint64_t sum = 1469598103934665603ull; const uint64_t *q = (const uint64_t *)back.contents; for (size_t k = 0; k < size_t(w) * h / 2; ++k) sum = (sum ^ q[k]) * 1099511628211ull; sums[i] = uint32_t(sum ^ sum >> 32);
            }
            printf("case %4u: %ux%u %u samples%s%s story %u, %u draws: colour %08x depth %08x%s |%s\n", n, w, h, samples, stencil ? " stencil" : "", reversed ? " reversed" : "", story, draws, sums[0], sums[1],
                   work.status == MTLCommandBufferStatusCompleted ? "" : " FAILED", what);
        }
    }
    return 0;
}
