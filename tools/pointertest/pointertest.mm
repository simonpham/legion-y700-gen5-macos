// tools/pointertest: shaders that turn a pointer into a number, calculate with it, and turn it back into a pointer: buffers and bytes, constant and device memory,
// threadgroup memory, one of two buffers by a condition. Metal Performance Shaders does this (dilate, erode).
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal pointertest.mm -o pointertest;  pointertest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <initializer_list>

static NSString *const source = @R"(
#include <metal_stdlib>
using namespace metal;
struct P { uint skip, pick, pad0, pad1; };
kernel void constantRead(constant uint *a [[buffer(0)]], constant P &p [[buffer(1)]], device uint *o [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    constant uint *q = reinterpret_cast<constant uint *>(reinterpret_cast<ulong>(a) + p.skip); o[i] = q[i]; }
kernel void deviceRead(const device uint *a [[buffer(0)]], constant P &p [[buffer(1)]], device uint *o [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    const device uint *q = reinterpret_cast<const device uint *>(reinterpret_cast<ulong>(a) + p.skip); o[i] = q[i]; }
kernel void deviceWrite(const device uint *a [[buffer(0)]], constant P &p [[buffer(1)]], device uint *o [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    device uint *q = reinterpret_cast<device uint *>(reinterpret_cast<ulong>(o) + i * 4); *q = a[i + p.skip / 4]; }
kernel void oneOfTwo(const device uint *a [[buffer(0)]], constant P &p [[buffer(1)]], device uint *o [[buffer(2)]], const device uint *b [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    const device uint *q = p.pick ? a : b; ulong n = reinterpret_cast<ulong>(q); o[i] = reinterpret_cast<const device uint *>(n + p.skip)[i]; }
kernel void inGroup(const device uint *a [[buffer(0)]], constant P &p [[buffer(1)]], device uint *o [[buffer(2)]], threadgroup uint *t [[threadgroup(0)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]]) {
    threadgroup uint u[80]; t[l] = 7; u[l + p.skip / 4] = a[i + p.skip / 4]; threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *q = reinterpret_cast<threadgroup uint *>(reinterpret_cast<ulong>(u) + p.skip); t[l] = q[l]; threadgroup_barrier(mem_flags::mem_threadgroup); o[i] = t[l]; }
kernel void difference(const device uint *a [[buffer(0)]], constant P &p [[buffer(1)]], device uint *o [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    ulong d = reinterpret_cast<ulong>(a + i + p.skip / 4) - reinterpret_cast<ulong>(a); o[i] = a[d / 4]; }
struct V { float4 at [[position]]; float size [[point_size]]; uint i [[flat]]; };
vertex V dots(uint i [[vertex_id]]) { return {float4((float(i % 8) + 0.5) / 4 - 1, 1 - (float(i / 8) + 0.5) / 4, 0, 1), 1, i}; }
fragment uint4 pixelRead(V v [[stage_in]], constant uint *a [[buffer(0)]], constant P &p [[buffer(1)]]) { constant uint *q = reinterpret_cast<constant uint *>(reinterpret_cast<ulong>(a) + p.skip); return q[v.i]; }
)";

int main() {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; NSError *err = nil; id<MTLLibrary> lib = [dev newLibraryWithSource:source options:nil error:&err]; if (!lib) { printf("%s\n", err.localizedDescription.UTF8String); return 2; }
        const uint32_t N = 64; int bad = 0, all = 0; id<MTLBuffer> a = [dev newBufferWithLength:4096 options:0], b = [dev newBufferWithLength:4096 options:0]; for (uint32_t i = 0; i < 1024; ++i) { ((uint32_t *)a.contents)[i] = 1000 + i; ((uint32_t *)b.contents)[i] = 5000 + i; }
        for (NSString *name in @[@"constantRead", @"deviceRead", @"deviceWrite", @"oneOfTwo", @"inGroup", @"difference"]) for (int bytes = 0; bytes < 2; ++bytes) for (uint32_t offset : {0u, 256u}) for (uint32_t skip : {0u, 16u, 48u}) for (uint32_t pick = 0; pick < 2; ++pick) {
            if (bytes && offset) continue; const bool two = [name isEqual:@"oneOfTwo"]; if (pick && !two) continue; id<MTLComputePipelineState> pso = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&err]; if (!pso) { printf("%s refused: %s\n", name.UTF8String, err.localizedDescription.UTF8String); ++bad; ++all; break; }
            id<MTLBuffer> o = [dev newBufferWithLength:N * 4 options:0]; const uint32_t p[4] = {skip, pick, 0, 0}; id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:pso]; if (bytes) [e setBytes:(const uint8_t *)a.contents + offset length:512 atIndex:0]; else [e setBuffer:a offset:offset atIndex:0];
            [e setBytes:p length:16 atIndex:1]; [e setBuffer:o offset:0 atIndex:2]; if (two) [e setBuffer:b offset:offset atIndex:3]; if ([name isEqual:@"inGroup"]) [e setThreadgroupMemoryLength:256 atIndex:0]; [e dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(N, 1, 1)]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t wrong = 0, first = 0; for (uint32_t i = 0; i < N; ++i) { const uint32_t want = (two && !pick ? 5000 : 1000) + (offset + skip) / 4 + i, got = ((uint32_t *)o.contents)[i]; if (got != want && !wrong++) first = got; } ++all;
            if (wrong || cb.error) { ++bad; printf("%s, %s, at %u, skip %u%s: %u of %u wrong, the first is %u %s\n", name.UTF8String, bytes ? "bytes" : "buffer", offset, skip, pick ? ", the first" : "", wrong, N, first, cb.error ? cb.error.localizedDescription.UTF8String : ""); } }
        // a pixel shader
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"dots"]; d.fragmentFunction = [lib newFunctionWithName:@"pixelRead"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Uint; id<MTLRenderPipelineState> rp = [dev newRenderPipelineStateWithDescriptor:d error:&err];
        if (!rp) { printf("pixelRead refused: %s\n", err.localizedDescription.UTF8String); ++bad; ++all; }
        for (int bytes = 0; rp && bytes < 2; ++bytes) for (uint32_t skip : {0u, 16u, 48u}) { MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Uint width:8 height:8 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate; id<MTLTexture> t = [dev newTextureWithDescriptor:td]; MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor]; pass.colorAttachments[0].texture = t; pass.colorAttachments[0].loadAction = MTLLoadActionClear; pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            const uint32_t p[4] = {skip, 0, 0, 0}; id<MTLBuffer> o = [dev newBufferWithLength:256 * 8 options:0]; id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:pass]; [e setRenderPipelineState:rp]; if (bytes) [e setFragmentBytes:a.contents length:512 atIndex:0]; else [e setFragmentBuffer:a offset:0 atIndex:0]; [e setFragmentBytes:p length:16 atIndex:1]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:64]; [e endEncoding];
            id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder]; [bl copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(8, 8, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:2048]; [bl endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t wrong = 0, first = 0; for (uint32_t i = 0; i < 64; ++i) { const uint32_t got = ((uint32_t *)o.contents)[i / 8 * 64 + i % 8 * 4]; if (got != 1000 + skip / 4 + i && !wrong++) first = got; } ++all; if (wrong) { ++bad; printf("pixelRead, %s, skip %u: %u of 64 wrong, the first is %u\n", bytes ? "bytes" : "buffer", skip, wrong, first); } }
        printf("%s: %d of %d ways wrong\n", dev.name.UTF8String, bad, all); return bad != 0;
    }
}
