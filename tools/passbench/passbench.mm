// passbench [FRAMES] [NAMEPART] (PASSBENCH_SAVE=FILE keeps the last scene's picture), passbench compare WIDTH A B: how long the graphics chip takes for pictures like a game's. One line a scene: milliseconds of the chip (the middle of
// FRAMES pictures), and a sum over the finished picture, which must not depend on where the driver keeps it while it draws.
//
// Our Metal driver draws a pass either into main memory or, tile by tile, into the chip's own fast memory. Its rules choose; run it three times to see
// whether they choose well (tools/live/passbench.sh does):
//   passbench                                    the driver's rules
//   NATIVE_METAL_FORCE_SYSMEM=1 passbench        everything in main memory
//   NATIVE_METAL_A840_SYSMEM_FIRST=0 passbench   tiles wherever a pass can have them
//
// xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o passbench passbench.mm
#import <Metal/Metal.h>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

static NSString *const kShaders = @R"(
#include <metal_stdlib>
using namespace metal;
struct Out { float4 at [[position]]; float2 uv; float3 normal; float shade; };
struct Object { float2 centre, size; float depth, turn; };
constant uint kGrid = 20;   // squares a side of an object
vertex Out object_vertex(uint v [[vertex_id]], uint i [[instance_id]], constant Object &o [[buffer(0)]]) {
    const uint square = v / 6, corner = v % 6;
    const uint2 c = uint2(corner == 1 || corner == 2 || corner == 4, corner == 2 || corner == 4 || corner == 5);
    const float2 p = (float2(square % kGrid, square / kGrid) + float2(c)) / float(kGrid);
    const float2 q = p * 2 - 1;
    const float bump = 0.05 * sin(q.x * 9 + o.turn) * cos(q.y * 7);
    Out r;
    r.at = float4(o.centre + float2(q.x * cos(o.turn) - q.y * sin(o.turn), q.x * sin(o.turn) + q.y * cos(o.turn)) * o.size, saturate(o.depth + bump * 0.1), 1);
    r.uv = p * 3; r.normal = normalize(float3(bump * 8, q.y * 0.3, 1)); r.shade = o.depth;
    return r;
}
static float3 light(float3 albedo, float3 n, float gloss) {
    float3 sum = albedo * 0.08;
    for (int i = 0; i < 4; ++i) {
        const float3 l = normalize(float3(cos(i * 1.7), sin(i * 2.3), 0.8));
        sum += albedo * max(dot(n, l), 0.0) * 0.3 + pow(max(dot(n, normalize(l + float3(0, 0, 1))), 0.0), 24) * gloss * 0.2;
    }
    return sum;
}
fragment float4 object_fragment(Out in [[stage_in]], texture2d<float> colours [[texture(0)]], sampler s [[sampler(0)]]) {
    const float4 a = colours.sample(s, in.uv), b = colours.sample(s, in.uv * 4.1 + 0.3);
    return float4(light(a.rgb * (0.5 + b.g), normalize(in.normal + (b.rgb - 0.5) * 0.4), a.a), 1);
}
struct Material { float4 albedo [[color(0)]]; float4 normal [[color(1)]]; float4 more [[color(2)]]; };
fragment Material gbuffer_fragment(Out in [[stage_in]], texture2d<float> colours [[texture(0)]], sampler s [[sampler(0)]]) {
    const float4 a = colours.sample(s, in.uv), b = colours.sample(s, in.uv * 4.1 + 0.3);
    return { float4(a.rgb * (0.5 + b.g), 1), float4(normalize(in.normal + (b.rgb - 0.5) * 0.4), 0), float4(a.a, in.shade, 0, 1) };
}
struct Flat { float4 at [[position]]; float2 uv; };
vertex Flat whole_vertex(uint v [[vertex_id]]) { const float2 p = float2((v << 1) & 2, v & 2); return { float4(p * 2 - 1, 0, 1), float2(p.x, 1 - p.y) }; }
fragment float4 lighting_fragment(Flat in [[stage_in]], texture2d<float> albedo [[texture(0)]], texture2d<float> normal [[texture(1)]], texture2d<float> more [[texture(2)]]) {
    const uint2 p = uint2(in.at.xy);
    return float4(light(albedo.read(p).rgb, normalize(normal.read(p).xyz + float3(0, 0, 1e-4)), more.read(p).x), 1);
}
fragment float4 blur_fragment(Flat in [[stage_in]], texture2d<float> from [[texture(0)]], sampler s [[sampler(0)]]) {
    float4 sum = 0; const float2 step = 1.5 / float2(from.get_width(), from.get_height());
    for (int i = -3; i <= 3; ++i) sum += from.sample(s, in.uv + step * float2(i, i * 0.5));
    return sum / 7;
}
vertex Flat spark_vertex(uint v [[vertex_id]], uint i [[instance_id]], constant float &seed [[buffer(0)]]) {
    const float2 c = float2((0x32 >> v) & 1 ? 1 : -1, (0x2c >> v) & 1 ? 1 : -1);
    const float2 at = fract(sin(float2(i + seed, i * 1.7 + seed) * 12.9898) * 43758.5453) * 2 - 1;
    return { float4(at + c * 0.12, 0.2, 1), c };
}
fragment float4 spark_fragment(Flat in [[stage_in]]) { const float f = saturate(1 - length(in.uv)); return float4(float3(1, 0.6, 0.3) * f, f) * 0.25; }
)";

struct Scene { const char *name; unsigned width, height, samples, objects; float size; bool gbuffer; unsigned sparks, posts; MTLPixelFormat format; bool backToFront; };
static const Scene kScenes[] = {
    {"300 objects",                    3040, 1904, 1,  300, 0.22f, false, 0, 0, MTLPixelFormatBGRA8Unorm, false},
    {"300 objects, 4 samples",         3040, 1904, 4,  300, 0.22f, false, 0, 0, MTLPixelFormatBGRA8Unorm, false},
    {"300 objects, back to front",     3040, 1904, 1,  300, 0.22f, false, 0, 0, MTLPixelFormatBGRA8Unorm, true},
    {"back to front, 2 samples",       3040, 1904, 2,  300, 0.22f, false, 0, 0, MTLPixelFormatBGRA8Unorm, true},
    {"back to front, 4 samples",       3040, 1904, 4,  300, 0.22f, false, 0, 0, MTLPixelFormatBGRA8Unorm, true},
    {"1500 small objects",             3040, 1904, 1, 1500, 0.06f, false, 0, 0, MTLPixelFormatBGRA8Unorm, false},
    {"1500 small objects, 4 samples",  3040, 1904, 4, 1500, 0.06f, false, 0, 0, MTLPixelFormatBGRA8Unorm, false},
    {"12 large objects",               3040, 1904, 1,   12, 0.80f, false, 0, 0, MTLPixelFormatBGRA8Unorm, false},
    {"12 large objects, 4 samples",    3040, 1904, 4,   12, 0.80f, false, 0, 0, MTLPixelFormatBGRA8Unorm, false},
    {"half floats and sparks",         3040, 1904, 1,  300, 0.22f, false, 24, 0, MTLPixelFormatRGBA16Float, false},
    {"half floats, sparks, 4 samples", 3040, 1904, 4,  300, 0.22f, false, 24, 0, MTLPixelFormatRGBA16Float, false},
    {"G-buffer and light",             3040, 1904, 1,  300, 0.22f, true,  0, 0, MTLPixelFormatRGBA16Float, false},
    {"G-buffer, light, sparks, 4 blurs", 3040, 1904, 1, 300, 0.22f, true, 24, 4, MTLPixelFormatRGBA16Float, false},
    {"1080p, 300 objects",             1920, 1080, 1,  300, 0.22f, false, 0, 0, MTLPixelFormatBGRA8Unorm, false},
    {"1080p, 300 objects, 4 samples",  1920, 1080, 4,  300, 0.22f, false, 0, 0, MTLPixelFormatBGRA8Unorm, false},
    {"1080p, G-buffer, sparks, 4 blurs", 1920, 1080, 1, 300, 0.22f, true, 24, 4, MTLPixelFormatRGBA16Float, false},
};
struct Object { float centre[2], size[2], depth, turn; };

// compare WIDTH A B: two saved pictures with 8 bits a colour. How many colours differ by how much, and where the worst is.
static int compare(unsigned width, const char *a, const char *b)
{
    auto file = [](const char *n) { std::vector<uint8_t> v; if (FILE *f = fopen(n, "rb")) { fseek(f, 0, SEEK_END); v.resize(ftell(f)); rewind(f); if (fread(v.data(), 1, v.size(), f) != v.size()) v.clear(); fclose(f); } return v; };
    const auto x = file(a), y = file(b); if (x.empty() || x.size() != y.size()) return printf("not two pictures of one size\n"), 1;
    size_t by[256] = {}, worst = 0; int most = -1; for (size_t i = 0; i < x.size(); ++i) { const int d = abs(x[i] - y[i]); ++by[d]; if (d > most) most = d, worst = i; }
    printf("of %zu colours differ by:", x.size()); for (int d = 0; d < 256; ++d) if (by[d] && (d < 6 || d == most)) printf(" %d: %zu ", d, by[d]);
    printf("\nthe worst at %zu, %zu: %d and %d\n", worst / 4 % width, worst / 4 / width, x[worst], y[worst]); return 0;
}

int main(int count, char **words)
{
    if (count == 5 && !strcmp(words[1], "compare")) return compare(atoi(words[2]), words[3], words[4]);
    @autoreleasepool {
        const int frames = count > 1 ? atoi(words[1]) : 15; const char *part = count > 2 ? words[2] : "";
        id<MTLDevice> device = MTLCreateSystemDefaultDevice(); NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:kShaders options:nil error:&error];
        if (!library) return printf("no shaders: %s\n", error.localizedDescription.UTF8String), 1;
        id<MTLCommandQueue> queue = [device newCommandQueue];
        MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.minFilter = sd.magFilter = MTLSamplerMinMagFilterLinear; sd.mipFilter = MTLSamplerMipFilterLinear;
        sd.sAddressMode = sd.tAddressMode = MTLSamplerAddressModeRepeat; sd.maxAnisotropy = 4;
        id<MTLSamplerState> sampler = [device newSamplerStateWithDescriptor:sd];
        // a texture with mipmaps, as a game's
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1024 height:1024 mipmapped:YES];
        td.usage = MTLTextureUsageShaderRead; id<MTLTexture> colours = [device newTextureWithDescriptor:td];
        { std::vector<uint32_t> px(1024 * 1024); uint32_t r = 1; for (size_t i = 0; i < px.size(); ++i) { r = r * 1664525 + 1013904223; px[i] = (r >> 8 & 0x3f3f3f3f) + (((i >> 5) ^ (i >> 15)) & 1 ? 0x80804020 : 0x20406080); }
          [colours replaceRegion:MTLRegionMake2D(0, 0, 1024, 1024) mipmapLevel:0 withBytes:px.data() bytesPerRow:4096];
          id<MTLCommandBuffer> b = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [b blitCommandEncoder]; [e generateMipmapsForTexture:colours]; [e endEncoding]; [b commit]; [b waitUntilCompleted]; }
        printf("passbench on %s, %d pictures a scene\n", device.name.UTF8String, frames);
        for (const Scene &s : kScenes) @autoreleasepool {
            if (!strstr(s.name, part)) continue;
            auto target = [&](MTLPixelFormat f, unsigned samples) {
                MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:s.width height:s.height mipmapped:NO];
                t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModePrivate;
                if (samples > 1) { t.textureType = MTLTextureType2DMultisample; t.sampleCount = samples; }
                return [device newTextureWithDescriptor:t]; };
            auto pipeline = [&](NSString *v, NSString *f, std::vector<MTLPixelFormat> formats, unsigned samples, bool depth, bool blend) {
                MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
                d.vertexFunction = [library newFunctionWithName:v]; d.fragmentFunction = [library newFunctionWithName:f]; d.rasterSampleCount = samples;
                for (size_t i = 0; i < formats.size(); ++i) d.colorAttachments[i].pixelFormat = formats[i];
                if (depth) d.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
                if (blend) { auto c = d.colorAttachments[0]; c.blendingEnabled = YES; c.sourceRGBBlendFactor = MTLBlendFactorOne; c.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
                    c.sourceAlphaBlendFactor = MTLBlendFactorOne; c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha; }
                NSError *why = nil; id<MTLRenderPipelineState> p = [device newRenderPipelineStateWithDescriptor:d error:&why];
                if (!p) { printf("%s: no pipeline %s: %s\n", s.name, f.UTF8String, why.localizedDescription.UTF8String); exit(1); }
                return p; };
            const std::vector<MTLPixelFormat> gformats = {MTLPixelFormatRGBA8Unorm, MTLPixelFormatRGBA16Float, MTLPixelFormatRGBA8Unorm};
            id<MTLRenderPipelineState> objects = pipeline(@"object_vertex", s.gbuffer ? @"gbuffer_fragment" : @"object_fragment", s.gbuffer ? gformats : std::vector<MTLPixelFormat>{s.format}, s.samples, true, false);
            id<MTLRenderPipelineState> lighting = s.gbuffer ? pipeline(@"whole_vertex", @"lighting_fragment", {s.format}, 1, false, false) : nil;
            id<MTLRenderPipelineState> sparks = s.sparks ? pipeline(@"spark_vertex", @"spark_fragment", {s.format}, s.samples, true, true) : nil;
            id<MTLRenderPipelineState> blur = s.posts ? pipeline(@"whole_vertex", @"blur_fragment", {s.format}, 1, false, false) : nil;
            MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthCompareFunction = MTLCompareFunctionLess; dd.depthWriteEnabled = YES;
            id<MTLDepthStencilState> less = [device newDepthStencilStateWithDescriptor:dd]; dd.depthWriteEnabled = NO; id<MTLDepthStencilState> look = [device newDepthStencilStateWithDescriptor:dd];
            id<MTLTexture> depth = target(MTLPixelFormatDepth32Float, s.samples), many = s.samples > 1 ? target(s.format, s.samples) : nil, result = target(s.format, 1), other = s.posts ? target(s.format, 1) : nil;
            id<MTLTexture> g[3] = {}; if (s.gbuffer) for (int i = 0; i < 3; ++i) g[i] = target(gformats[i], 1);
            std::vector<Object> list(s.objects); uint32_t r = 7; auto next = [&] { r = r * 1664525 + 1013904223; return float(r >> 8) / float(1 << 24); };
            for (unsigned i = 0; i < s.objects; ++i) { const float order = (i + 0.5f) / s.objects;
                list[i] = {{next() * 2 - 1, next() * 2 - 1}, {s.size * s.height / s.width * (0.6f + next()), s.size * (0.6f + next())}, 0.05f + 0.9f * (s.backToFront ? 1 - order : order * 0.5f + next() * 0.5f), next() * 6}; }
            std::vector<double> times; id<MTLTexture> last = result;
            const NSUInteger pixel = s.format == MTLPixelFormatRGBA16Float ? 8 : 4, row = s.width * pixel; id<MTLBuffer> back = [device newBufferWithLength:row * s.height options:MTLResourceStorageModeShared];
            bool failed = false;
            for (int n = 0; n < frames + 3; ++n) @autoreleasepool {
                id<MTLCommandBuffer> work = [queue commandBuffer];
                MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new];
                if (s.gbuffer) for (int i = 0; i < 3; ++i) { p.colorAttachments[i].texture = g[i]; p.colorAttachments[i].loadAction = MTLLoadActionClear; p.colorAttachments[i].storeAction = MTLStoreActionStore; }
                else { p.colorAttachments[0].texture = many ? many : result; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].clearColor = MTLClearColorMake(0.1, 0.2, 0.3, 1);
                    p.colorAttachments[0].storeAction = many ? MTLStoreActionMultisampleResolve : MTLStoreActionStore; if (many) p.colorAttachments[0].resolveTexture = result; }
                p.depthAttachment.texture = depth; p.depthAttachment.loadAction = MTLLoadActionClear; p.depthAttachment.clearDepth = 1; p.depthAttachment.storeAction = s.gbuffer && s.sparks ? MTLStoreActionStore : MTLStoreActionDontCare;
                id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:p];
                [e setRenderPipelineState:objects]; [e setDepthStencilState:less]; [e setFragmentTexture:colours atIndex:0]; [e setFragmentSamplerState:sampler atIndex:0];
                for (const Object &o : list) { [e setVertexBytes:&o length:sizeof o atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:20 * 20 * 6]; }
                auto drawSparks = [&](id<MTLRenderCommandEncoder> to) { [to setRenderPipelineState:sparks]; [to setDepthStencilState:look];
                    for (unsigned i = 0; i < s.sparks; ++i) { const float seed = i * 3.1f; [to setVertexBytes:&seed length:4 atIndex:0]; [to drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:40]; } };
                if (s.sparks && !s.gbuffer) drawSparks(e);
                [e endEncoding];
                if (s.gbuffer) {
                    MTLRenderPassDescriptor *q = [MTLRenderPassDescriptor new]; q.colorAttachments[0].texture = result; q.colorAttachments[0].loadAction = MTLLoadActionDontCare; q.colorAttachments[0].storeAction = MTLStoreActionStore;
                    e = [work renderCommandEncoderWithDescriptor:q]; [e setRenderPipelineState:lighting]; for (int i = 0; i < 3; ++i) [e setFragmentTexture:g[i] atIndex:i];
                    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
                    if (s.sparks) { q.colorAttachments[0].loadAction = MTLLoadActionLoad; q.depthAttachment.texture = depth; q.depthAttachment.loadAction = MTLLoadActionLoad; q.depthAttachment.storeAction = MTLStoreActionDontCare;
                        e = [work renderCommandEncoderWithDescriptor:q]; drawSparks(e); [e endEncoding]; }
                }
                last = result;
                for (unsigned i = 0; i < s.posts; ++i) { id<MTLTexture> to = last == result ? other : result;
                    MTLRenderPassDescriptor *q = [MTLRenderPassDescriptor new]; q.colorAttachments[0].texture = to; q.colorAttachments[0].loadAction = MTLLoadActionDontCare; q.colorAttachments[0].storeAction = MTLStoreActionStore;
                    e = [work renderCommandEncoderWithDescriptor:q]; [e setRenderPipelineState:blur]; [e setFragmentTexture:last atIndex:0]; [e setFragmentSamplerState:sampler atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; last = to; }
                [work commit]; [work waitUntilCompleted];
                if (work.status != MTLCommandBufferStatusCompleted) { failed = true; break; }
                if (n >= 3) times.push_back((work.GPUEndTime - work.GPUStartTime) * 1000);
            }
            if (failed) { printf("%-34s FAILED\n", s.name); continue; }
            id<MTLCommandBuffer> work = [queue commandBuffer]; id<MTLBlitCommandEncoder> b = [work blitCommandEncoder];
            [b copyFromTexture:last sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(s.width, s.height, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * s.height];
            [b endEncoding]; [work commit]; [work waitUntilCompleted];
            uint64_t sum = 1469598103934665603ull; const uint64_t *w = (const uint64_t *)back.contents; for (size_t i = 0; i < row * s.height / 8; ++i) sum = (sum ^ w[i]) * 1099511628211ull;
            if (const char *to = getenv("PASSBENCH_SAVE")) if (FILE *f = fopen(to, "wb")) { fwrite(back.contents, 1, row * s.height, f); fclose(f); }
            std::sort(times.begin(), times.end());
            printf("%-34s %7.2f ms   least %6.2f most %6.2f   picture %08x\n", s.name, times[times.size() / 2], times.front(), times.back(), unsigned(sum ^ sum >> 32));
        }
    }
    return 0;
}
