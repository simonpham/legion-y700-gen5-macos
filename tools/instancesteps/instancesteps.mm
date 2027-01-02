// instancesteps: vertex buffers that move on once for every N instances (MTLVertexStepFunctionPerInstance with a stepRate), beside ones that move on for each vertex or
// never. Every instance draws one pixel and writes what it was given; the CPU knows the answer.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal tools/instancesteps/instancesteps.mm -o instancesteps && ./instancesteps
// Measured on an M1 Pro: element = base instance + (instance - base instance) / rate, in every kind of draw.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <string>
#include <vector>

static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
struct In { uint a [[attribute(0)]]; uint b [[attribute(1)]]; uint v [[attribute(2)]]; };
struct Out { float4 p [[position]]; float size [[point_size]]; uint4 value [[flat]]; };
vertex Out vs(In in [[stage_in]], uint i [[instance_id]], uint base [[base_instance]]) { Out o; o.p = float4((i - base + 0.5f) / 64 - 1, 0, 0, 1); o.size = 1; o.value = uint4(in.a, in.b, in.v, i); return o; }
fragment uint4 fs(Out in [[stage_in]]) { return in.value; }
)";

int main()
{
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice(); NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:kSource options:nil error:&error];
        if (!library) { printf("%s\n", error.localizedDescription.UTF8String); return 2; }
        std::vector<uint32_t> numbers(1024); for (unsigned n = 0; n < 1024; ++n) numbers[n] = n * 3 + 1;
        id<MTLBuffer> buffer = [device newBufferWithBytes:numbers.data() length:4096 options:0]; const uint16_t zero[4] = {2, 2, 2, 2}; id<MTLBuffer> index = [device newBufferWithBytes:zero length:8 options:0];
        unsigned cases = 0, wrong = 0;
        for (unsigned a : {1u, 2u, 3u, 7u, 100u}) for (unsigned b : {1u, 4u}) for (unsigned base : {0u, 5u}) for (int kind = 0; kind < 3; ++kind) {
            const std::string name = "rates " + std::to_string(a) + " and " + std::to_string(b) + ", from instance " + std::to_string(base) + (kind == 1 ? ", indexed" : kind == 2 ? ", numbers from a buffer" : "");
            ++cases;
            MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
            d.vertexFunction = [library newFunctionWithName:@"vs"]; d.fragmentFunction = [library newFunctionWithName:@"fs"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Uint;
            MTLVertexDescriptor *v = [MTLVertexDescriptor vertexDescriptor];
            for (unsigned n = 0; n < 3; ++n) v.attributes[n].format = MTLVertexFormatUInt, v.attributes[n].bufferIndex = n + 1, v.layouts[n + 1].stride = 4;
            v.layouts[1].stepFunction = v.layouts[2].stepFunction = MTLVertexStepFunctionPerInstance; v.layouts[1].stepRate = a; v.layouts[2].stepRate = b;
            d.vertexDescriptor = v;
            id<MTLRenderPipelineState> pipeline = [device newRenderPipelineStateWithDescriptor:d error:&error];
            if (!pipeline) { ++wrong; printf("%-60s refused: %s\n", name.c_str(), error.localizedDescription.UTF8String); continue; }
            MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Uint width:128 height:1 mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModeShared;
            id<MTLTexture> picture = [device newTextureWithDescriptor:t];
            MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = picture; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLCommandBuffer> c = [[device newCommandQueue] commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:p];
            [e setRenderPipelineState:pipeline]; for (unsigned n = 1; n < 4; ++n) [e setVertexBuffer:buffer offset:n * 40 atIndex:n];
            constexpr unsigned kCount = 100;
            if (kind == 0) [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:2 vertexCount:1 instanceCount:kCount baseInstance:base];
            if (kind == 1) [e drawIndexedPrimitives:MTLPrimitiveTypePoint indexCount:1 indexType:MTLIndexTypeUInt16 indexBuffer:index indexBufferOffset:0 instanceCount:kCount baseVertex:0 baseInstance:base];
            if (kind == 2) { const MTLDrawPrimitivesIndirectArguments words = {1, kCount, 2, base}; [e drawPrimitives:MTLPrimitiveTypePoint indirectBuffer:[device newBufferWithBytes:&words length:sizeof words options:0] indirectBufferOffset:0]; }
            [e endEncoding]; [c commit]; [c waitUntilCompleted];
            uint32_t got[128][4]; [picture getBytes:got bytesPerRow:sizeof got fromRegion:MTLRegionMake2D(0, 0, 128, 1) mipmapLevel:0];
            unsigned bad = 0; char first[120] = "";
            for (unsigned i = 0; i < kCount; ++i) {
                const uint32_t want[4] = {numbers[10 + base + i / a], numbers[20 + base + i / b], numbers[32], base + i};
                for (unsigned n = 0; n < 4; ++n) if (got[i][n] != want[n] && !bad++) snprintf(first, sizeof first, ", first instance %u number %u: %u instead of %u", i, n, got[i][n], want[n]);
            }
            if (bad || c.status != MTLCommandBufferStatusCompleted) ++wrong, printf("%-60s %u of %u wrong%s\n", name.c_str(), bad, kCount * 4, first);
        }
        printf("%s: %u of %u cases wrong\n", device.name.UTF8String, wrong, cases);
        return wrong != 0;
    }
}
