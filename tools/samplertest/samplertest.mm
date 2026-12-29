// tools/samplertest: what a sampler's own settings do (LOD bias and reduction mode, since macOS 26), and depth tests in very small pictures.
// Prints numbers, one line a case; the same program on a Mac with an Apple chip is the reference: samplertest.sh compares the two.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <vector>
static id<MTLDevice> gpu;
static id<MTLCommandQueue> queue;
static NSString *const kProgram = @R"(
#include <metal_stdlib>
using namespace metal;
struct Ask { float2 at, step; float bias; uint how; };
kernel void ask(texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], constant Ask *a [[buffer(0)]], device float4 *out [[buffer(1)]],
                uint i [[thread_position_in_grid]])
{
    const constant Ask &q = a[i];
    switch (q.how) {
    case 0: out[i] = t.sample(s, q.at, gradient2d(float2(q.step.x, 0), float2(0, q.step.y))); break;
    case 1: out[i] = t.sample(s, q.at, level(q.bias)); break;
    default: out[i] = t.sample(s, q.at); break;
    }
}
constexpr sampler inside(filter::linear, mip_filter::linear, address::repeat, bias(1.25));
constexpr sampler least(filter::linear, reduction::minimum), most(filter::linear, reduction::maximum);
kernel void own(texture2d<float> mips [[texture(0)]], texture2d<float> noise [[texture(1)]], constant Ask *a [[buffer(0)]], device float4 *out [[buffer(1)]],
                uint i [[thread_position_in_grid]])
{
    out[i] = float4(mips.sample(inside, a[i].at, gradient2d(float2(a[i].step.x, 0), float2(0, a[i].step.y))).x, noise.sample(least, a[i].at).x,
                    noise.sample(most, a[i].at).x, 1);
}
struct Corner { float4 at [[position]]; float2 uv; };
vertex Corner corner(uint v [[vertex_id]], constant float2 &scale [[buffer(0)]])
{
    const float2 p = float2(v & 1, v >> 1);
    return {float4(p * 2 - 1, 0, 1), p * scale};
}
fragment float4 picture(Corner c [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], constant float &more [[buffer(0)]])
{
    return t.sample(s, c.uv, bias(more));
}
struct Flat { float4 at [[position]]; float4 colour; };
vertex Flat flat_corner(uint v [[vertex_id]], constant float4 *box [[buffer(0)]], constant float4 *colour [[buffer(1)]], constant float &z [[buffer(2)]])
{
    const float2 p = float2(v & 1, v >> 1);
    return {float4(mix(box->xy, box->zw, p), z, 1), *colour};
}
fragment float4 flat_colour(Flat f [[stage_in]]) { return f.colour; }
)";
struct Ask { float at[2], step[2], bias; uint32_t how, pad[0]; };
static id<MTLLibrary> library;
static id<MTLComputePipelineState> compute(NSString *name)
{
    NSError *error = nil;
    id<MTLComputePipelineState> p = [gpu newComputePipelineStateWithFunction:[library newFunctionWithName:name] error:&error];
    if (!p) printf("no program %s: %s\n", name.UTF8String, error.localizedDescription.UTF8String), exit(2);
    return p;
}
static id<MTLTexture> steps()                                                   // 64x64, level l is l / 6
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:64 height:64 mipmapped:YES];
    id<MTLTexture> t = [gpu newTextureWithDescriptor:d];
    for (NSUInteger l = 0; l < t.mipmapLevelCount; ++l) {
        const NSUInteger w = 64 >> l;
        std::vector<float> v(w * w, l / 6.f);
        [t replaceRegion:MTLRegionMake2D(0, 0, w, w) mipmapLevel:l withBytes:v.data() bytesPerRow:w * 4];
    }
    return t;
}
static id<MTLTexture> noise(MTLPixelFormat format)
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:8 height:8 mipmapped:NO];
    id<MTLTexture> t = [gpu newTextureWithDescriptor:d];
    uint8_t v[256]; uint32_t x = 12345;
    for (uint8_t &b : v) x = x * 1103515245 + 12345, b = x >> 16;
    if (format == MTLPixelFormatR32Float) for (int i = 0; i < 64; ++i) ((float *)v)[i] = v[i] / 255.f;
    [t replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:v bytesPerRow:32];
    return t;
}
static void ask(const char *name, id<MTLSamplerState> s, id<MTLTexture> t, const std::vector<Ask> &asks, id<MTLComputePipelineState> p, id<MTLTexture> second = nil)
{
    id<MTLBuffer> in = [gpu newBufferWithBytes:asks.data() length:asks.size() * sizeof(Ask) options:0], out = [gpu newBufferWithLength:asks.size() * 16 options:0];
    id<MTLCommandBuffer> b = [queue commandBuffer];
    id<MTLComputeCommandEncoder> e = [b computeCommandEncoder];
    [e setComputePipelineState:p], [e setTexture:t atIndex:0], [e setBuffer:in offset:0 atIndex:0], [e setBuffer:out offset:0 atIndex:1];
    if (second) [e setTexture:second atIndex:1];
    if (s) [e setSamplerState:s atIndex:0];
    [e dispatchThreads:MTLSizeMake(asks.size(), 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)], [e endEncoding], [b commit], [b waitUntilCompleted];
    printf("%-26s", name);
    const float *f = (const float *)out.contents;
    for (size_t i = 0; i < asks.size(); ++i) for (int c = 0; c < (second ? 3 : 1); ++c) printf(" %.3f", f[4 * i + c]);
    printf("%s\n", b.status == MTLCommandBufferStatusCompleted ? "" : " FAILED");
}
static void draw(const char *name, id<MTLSamplerState> s, id<MTLTexture> t, float scale, float more)     // one 32x32 picture, the middle pixel
{
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [library newFunctionWithName:@"corner"], d.fragmentFunction = [library newFunctionWithName:@"picture"];
    d.colorAttachments[0].pixelFormat = MTLPixelFormatR32Float;
    MTLTextureDescriptor *o = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:32 height:32 mipmapped:NO];
    o.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> out = [gpu newTextureWithDescriptor:o];
    MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
    r.colorAttachments[0].texture = out, r.colorAttachments[0].loadAction = MTLLoadActionClear, r.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> b = [queue commandBuffer];
    id<MTLRenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:r];
    const float scales[2] = {scale, scale};
    [e setRenderPipelineState:[gpu newRenderPipelineStateWithDescriptor:d error:nil]], [e setVertexBytes:scales length:8 atIndex:0];
    [e setFragmentTexture:t atIndex:0], [e setFragmentSamplerState:s atIndex:0], [e setFragmentBytes:&more length:4 atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4], [e endEncoding], [b commit], [b waitUntilCompleted];
    float v[1024];
    [out getBytes:v bytesPerRow:128 fromRegion:MTLRegionMake2D(0, 0, 32, 32) mipmapLevel:0];
    printf("%-26s %.3f\n", name, v[16 * 32 + 16]);
}
// Three boxes: red over everything at 0.5, green over everything behind it, blue in front over the left half. Then the same against the depth as it was left.
static int depth(NSUInteger w, NSUInteger h, MTLPixelFormat format)
{
    static NSMutableDictionary *made = [NSMutableDictionary new];
    id<MTLRenderPipelineState> p = made[@(format)];
    if (!p) {
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [library newFunctionWithName:@"flat_corner"], d.fragmentFunction = [library newFunctionWithName:@"flat_colour"];
        d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm, d.depthAttachmentPixelFormat = format;
        made[@(format)] = p = [gpu newRenderPipelineStateWithDescriptor:d error:nil];
    }
    MTLTextureDescriptor *o = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:NO];
    o.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> colour = [gpu newTextureWithDescriptor:o];
    o.pixelFormat = format, o.storageMode = MTLStorageModePrivate;
    id<MTLTexture> far = [gpu newTextureWithDescriptor:o];
    MTLDepthStencilDescriptor *s = [MTLDepthStencilDescriptor new];
    s.depthCompareFunction = MTLCompareFunctionLess, s.depthWriteEnabled = YES;
    id<MTLDepthStencilState> state = [gpu newDepthStencilStateWithDescriptor:s];
    id<MTLCommandBuffer> b = [queue commandBuffer];
    struct Box { float at[4], colour[4], z; };
    const Box boxes[2][3] = {{{{-1, -1, 1, 1}, {1, 0, 0, 1}, .5f}, {{-1, -1, 1, 1}, {0, 1, 0, 1}, .7f}, {{-1, -1, 0, 1}, {0, 0, 1, 1}, .3f}},
                             {{{-1, -1, 1, 1}, {1, 1, 0, 1}, .6f}, {{0, -1, 1, 1}, {1, 1, 1, 1}, .4f}, {{-1, -1, 0, 1}, {0, 1, 1, 1}, .35f}}};
    for (int pass = 0; pass < 2; ++pass) {
        MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
        r.colorAttachments[0].texture = colour, r.colorAttachments[0].storeAction = MTLStoreActionStore, r.depthAttachment.texture = far;
        r.depthAttachment.storeAction = MTLStoreActionStore, r.depthAttachment.clearDepth = 1;
        r.colorAttachments[0].loadAction = r.depthAttachment.loadAction = pass ? MTLLoadActionLoad : MTLLoadActionClear;
        id<MTLRenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:r];
        [e setRenderPipelineState:p], [e setDepthStencilState:state];
        for (const Box &x : boxes[pass]) {
            [e setVertexBytes:x.at length:16 atIndex:0], [e setVertexBytes:x.colour length:16 atIndex:1], [e setVertexBytes:&x.z length:4 atIndex:2];
            [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
        }
        [e endEncoding];
    }
    [b commit], [b waitUntilCompleted];
    std::vector<uint32_t> v(w * h);
    [colour getBytes:v.data() bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    int wrong = 0;                                                              // left of the middle blue stays, right of it white
    for (NSUInteger y = 0; y < h; ++y) for (NSUInteger x = 0; x < w; ++x) wrong += 2 * x + 1 != w && v[y * w + x] != (2 * x + 1 < w ? 0xffff0000u : 0xffffffffu);
    return wrong;
}
int main()
{
    @autoreleasepool {
        gpu = MTLCreateSystemDefaultDevice(), queue = [gpu newCommandQueue];
        NSError *error = nil;
        MTLCompileOptions *o = [MTLCompileOptions new];
        library = [gpu newLibraryWithSource:kProgram options:o error:&error];
        if (!library) return printf("no library: %s\n", error.localizedDescription.UTF8String), 2;
        fprintf(stderr, "%s\n", gpu.name.UTF8String);
        id<MTLTexture> mips = steps();
        std::vector<Ask> lods, points;
        for (const float l : {0.f, .5f, 1.f, 2.25f, 4.f}) lods.push_back({{.3f, .3f}, {exp2f(l) / 64, exp2f(l) / 64}, 0, 0});
        for (const float l : {0.f, 1.f, 2.5f}) lods.push_back({{.3f, .3f}, {}, l, 1});
        for (int i = 0; i < 8; ++i) points.push_back({{.07f + .11f * i, .93f - .12f * i}, {1 / 64.f, 1 / 64.f}, 0, 2});
        MTLSamplerDescriptor *d = [MTLSamplerDescriptor new];
        d.minFilter = d.magFilter = MTLSamplerMinMagFilterLinear, d.mipFilter = MTLSamplerMipFilterLinear, d.sAddressMode = d.tAddressMode = MTLSamplerAddressModeRepeat;
        char name[64];
        for (const float bias : {0.f, .75f, 1.f, -1.f, 2.5f, -20.f, 20.f}) {
            d.lodBias = bias;
            id<MTLSamplerState> s = [gpu newSamplerStateWithDescriptor:d];
            snprintf(name, sizeof name, "bias %.2f", bias), ask(name, s, mips, lods, compute(@"ask"));
            snprintf(name, sizeof name, "bias %.2f drawn", bias), draw(name, s, mips, 2, 0);
            snprintf(name, sizeof name, "bias %.2f drawn, + 0.5", bias), draw(name, s, mips, 2, .5f);
        }
        d.lodBias = 1.5f, d.lodMinClamp = 2, d.lodMaxClamp = 3;
        ask("bias 1.5, from 2 to 3", [gpu newSamplerStateWithDescriptor:d], mips, lods, compute(@"ask"));
        d.lodBias = 0, d.lodMinClamp = 0, d.lodMaxClamp = FLT_MAX;
        for (const MTLPixelFormat format : {MTLPixelFormatR32Float, MTLPixelFormatRGBA8Unorm}) for (int m = 0; m < 3; ++m) for (int near = 0; near < 2; ++near) {
            d.reductionMode = MTLSamplerReductionMode(m), d.minFilter = d.magFilter = near ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
            snprintf(name, sizeof name, "%s %s%s", format == MTLPixelFormatR32Float ? "float" : "8 bit", m == 0 ? "average" : m == 1 ? "minimum" : "maximum", near ? ", nearest" : "");
            ask(name, [gpu newSamplerStateWithDescriptor:d], noise(format), points, compute(@"ask"));
        }
        for (Ask &p : points) p.how = 0;
        ask("samplers in the program", nil, mips, points, compute(@"own"), noise(MTLPixelFormatRGBA8Unorm));
        for (const MTLPixelFormat format : {MTLPixelFormatDepth32Float, MTLPixelFormatDepth32Float_Stencil8, MTLPixelFormatDepth16Unorm}) {
            int bad = 0, cases = 0;
            for (NSUInteger w = 1; w <= 34; w += w < 18 ? 1 : 5) for (NSUInteger h = 1; h <= 34; h += h < 18 ? 1 : 5) ++cases, bad += depth(w, h, format) != 0;
            printf("depth format %lu: %d of %d small pictures wrong\n", (unsigned long)format, bad, cases);
        }
    }
    return 0;
}
