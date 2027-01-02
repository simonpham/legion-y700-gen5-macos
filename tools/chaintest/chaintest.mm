// tools/chaintest: a texture chosen by what another texture holds, up to six in a row. Every thread begins with another one, so each lookup of the chain takes another
// texture in every thread, which the chip does only when the compiler says so for that lookup. Read in a kernel, sampled in a drawing with the sampler chosen on the
// way, and written. Against the same walk on the processor. BACKLOG 231.
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o chaintest chaintest.mm && codesign -s - -f chaintest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <vector>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct Bag { array<texture2d<uint>, 16> pick [[id(0)]]; array<texture2d<float>, 16> color [[id(16)]]; array<sampler, 2> how [[id(32)]]; array<texture2d<float, access::write>, 16> shelf [[id(34)]]; };
constant int depth [[function_constant(0)]];
static uint walk(constant Bag &bag, uint2 at, uint n) {
    if (depth > 1) n = bag.pick[n & 15].read(at).x; if (depth > 2) n = bag.pick[n & 15].read(at).x; if (depth > 3) n = bag.pick[n & 15].read(at).x;
    if (depth > 4) n = bag.pick[n & 15].read(at).x; if (depth > 5) n = bag.pick[n & 15].read(at).x; return n & 15; }
kernel void reads(constant Bag &bag [[buffer(0)]], constant uint2 &at [[buffer(1)]], device uint *which [[buffer(2)]], device float4 *out [[buffer(3)]], uint id [[thread_position_in_grid]]) { out[id] = bag.color[walk(bag, at, which[id])].read(at); }
kernel void writes(constant Bag &bag [[buffer(0)]], constant uint2 &at [[buffer(1)]], device uint *which [[buffer(2)]], uint id [[thread_position_in_grid]]) { uint n = walk(bag, at, which[id]); bag.shelf[n].write(float4(n, id, 7, 1), uint2(id, 0)); }
struct V { float4 p [[position]]; };
vertex V corners(uint i [[vertex_id]]) { return {float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1)}; }
fragment float4 samples(V v [[stage_in]], constant Bag &bag [[buffer(0)]], constant uint2 &at [[buffer(1)]], device uint *which [[buffer(2)]]) {
    const uint n = walk(bag, at, which[uint(v.p.y) * 64 + uint(v.p.x)]); return bag.color[n].sample(bag.how[n & 1], float2(at) / 4 + 0.25, level(0)); }
)";
int main()
{
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSError *err = nil; const uint32_t threads = 4096, side = 4;
        id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSource) options:nil error:&err]; if (!lib) return printf("%s\n", err.localizedDescription.UTF8String), 2;
        auto texture = [&](MTLPixelFormat f, uint32_t w, uint32_t h, MTLTextureUsage u) { MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.usage = u; d.storageMode = MTLStorageModeShared; return [dev newTextureWithDescriptor:d]; };
        NSMutableArray<id<MTLTexture>> *all = [NSMutableArray new]; id<MTLBuffer> bag = [dev newBufferWithLength:8 * 64 options:MTLResourceStorageModeShared]; MTLResourceID *ids = (MTLResourceID *)bag.contents;
        auto next = [&](uint32_t n, uint32_t x, uint32_t y) { return (n * 5 + x * 3 + y * 7 + 9) & 15; }; auto shade = [](uint32_t n, uint32_t x, uint32_t y) { return float(n * 16 + y * 4 + x); };
        for (uint32_t n = 0; n < 16; ++n) {
            uint32_t p[side * side]; float c[side * side * 4]; for (uint32_t y = 0; y < side; ++y) for (uint32_t x = 0; x < side; ++x) p[y * side + x] = next(n, x, y), c[(y * side + x) * 4] = shade(n, x, y), c[(y * side + x) * 4 + 1] = n, c[(y * side + x) * 4 + 2] = 0, c[(y * side + x) * 4 + 3] = 1;
            id<MTLTexture> a = texture(MTLPixelFormatR32Uint, side, side, MTLTextureUsageShaderRead), b = texture(MTLPixelFormatRGBA32Float, side, side, MTLTextureUsageShaderRead), s = texture(MTLPixelFormatRGBA32Float, threads, 1, MTLTextureUsageShaderWrite);
            [a replaceRegion:MTLRegionMake2D(0, 0, side, side) mipmapLevel:0 withBytes:p bytesPerRow:side * 4]; [b replaceRegion:MTLRegionMake2D(0, 0, side, side) mipmapLevel:0 withBytes:c bytesPerRow:side * 16];
            [all addObjectsFromArray:@[a, b, s]]; ids[n] = a.gpuResourceID; ids[16 + n] = b.gpuResourceID; ids[34 + n] = s.gpuResourceID;
        }
        // Both samplers are at the middle of four texels: one takes the nearest, one the mean of the four.
        id<MTLSamplerState> how[2]; for (int i = 0; i < 2; ++i) { MTLSamplerDescriptor *d = [MTLSamplerDescriptor new]; d.minFilter = d.magFilter = i ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest; d.supportArgumentBuffers = YES; how[i] = [dev newSamplerStateWithDescriptor:d]; ids[32 + i] = how[i].gpuResourceID; }
        id<MTLBuffer> which = [dev newBufferWithLength:threads * 4 options:MTLResourceStorageModeShared], out = [dev newBufferWithLength:threads * 16 options:MTLResourceStorageModeShared]; for (uint32_t i = 0; i < threads; ++i) ((uint32_t *)which.contents)[i] = (i * 2654435761u >> 20) & 15;
        id<MTLTexture> picture = texture(MTLPixelFormatRGBA32Float, 64, 64, MTLTextureUsageRenderTarget); int wrong = 0;
        for (int depth = 1; depth <= 6; ++depth) for (const char *name : {"reads", "writes", "samples"}) {
            MTLFunctionConstantValues *k = [MTLFunctionConstantValues new]; [k setConstantValue:&depth type:MTLDataTypeInt atIndex:0]; id<MTLFunction> f = [lib newFunctionWithName:@(name) constantValues:k error:&err]; const bool draw = !strcmp(name, "samples"), store = !strcmp(name, "writes");
            const uint32_t at[2] = {1, 2}; id<MTLCommandBuffer> cb = [q commandBuffer]; std::vector<float> got(threads * 4);
            if (draw) {
                MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"corners"]; d.fragmentFunction = f; d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float; id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:d error:&err];
                if (!p) { printf("%s: %s\n", name, err.localizedDescription.UTF8String), ++wrong; continue; }
                MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.colorAttachments[0].texture = picture; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:r]; [e setRenderPipelineState:p];
                [e setFragmentBuffer:bag offset:0 atIndex:0]; [e setFragmentBytes:at length:8 atIndex:1]; [e setFragmentBuffer:which offset:0 atIndex:2]; for (id<MTLTexture> t in all) [e useResource:t usage:t.width == side ? MTLResourceUsageRead : MTLResourceUsageWrite stages:MTLRenderStageFragment]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
            } else {
                id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:f error:&err]; if (!p) { printf("%s: %s\n", name, err.localizedDescription.UTF8String), ++wrong; continue; }
                id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:p]; [e setBuffer:bag offset:0 atIndex:0]; [e setBytes:at length:8 atIndex:1]; [e setBuffer:which offset:0 atIndex:2]; [e setBuffer:out offset:0 atIndex:3]; for (id<MTLTexture> t in all) [e useResource:t usage:t.width == side ? MTLResourceUsageRead : MTLResourceUsageWrite];
                [e dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding];
            }
            [cb commit]; [cb waitUntilCompleted]; if (draw) [picture getBytes:got.data() bytesPerRow:64 * 16 fromRegion:MTLRegionMake2D(0, 0, 64, 64) mipmapLevel:0]; else if (!store) memcpy(got.data(), out.contents, threads * 16);
            std::vector<std::vector<float>> shelves; if (store) for (uint32_t n = 0; n < 16; ++n) { shelves.emplace_back(threads * 4); [all[n * 3 + 2] getBytes:shelves[n].data() bytesPerRow:threads * 16 fromRegion:MTLRegionMake2D(0, 0, threads, 1) mipmapLevel:0]; }
            uint32_t bad = 0, first = 0; for (uint32_t i = 0; i < threads; ++i) {
                uint32_t n = ((uint32_t *)which.contents)[i]; for (int d = 1; d < depth; ++d) n = next(n, at[0], at[1]);
                // In the drawing the place is between the texels (1,2) (2,2) (1,3) (2,3); the nearest is the last of them.
                const float want = store ? float(n) : !draw ? shade(n, 1, 2) : n & 1 ? shade(n, 1, 2) + 2.5f : shade(n, 2, 3), has = store ? shelves[n][i * 4] : got[i * 4]; const bool ok = std::fabs(want - has) < 0.01f && (!store || shelves[n][i * 4 + 1] == i); if (!ok && !bad++) first = i; }
            printf("%d in a row, %-8s %s%s", depth, name, bad ? "WRONG" : "right", cb.error ? " (error)" : ""); if (bad) printf(", %u of %u threads, the first is %u", bad, threads, first); printf("\n"); wrong += bad || cb.error;
        }
        printf("%d of 18 wrong\n", wrong); return wrong != 0;
    }
}
