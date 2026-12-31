// rereads [PART]: a buffer is read, changed and read again, many times over. Reads of a buffer that a shader only reads may go through the chip's texture path,
// which has a cache of its own: each way to change a buffer must be followed by a read that sees the new values. Prints how many numbers were old.
// The control: a driver built without the packet that clears this cache (CP_CCHE_INVALIDATE) reads old numbers in 28 of the 74 cases, so the test does see them.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstring>
#include <initializer_list>
static id<MTLDevice> D; static id<MTLCommandQueue> Q; static id<MTLLibrary> L;
static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct R { uint round, mask, at; };\n"
"static inline uint value(uint round, uint i) { return round * 1000003u + i * 7u; }\n"
"kernel void change(device uint *x [[buffer(0)]], constant R &r [[buffer(1)]], uint i [[thread_position_in_grid]]) { x[i] = value(r.round, i); }\n"
"kernel void change_atomic(device atomic_uint *x [[buffer(0)]], constant R &r [[buffer(1)]], uint i [[thread_position_in_grid]]) { atomic_store_explicit(x + i, value(r.round, i), memory_order_relaxed); }\n"
"kernel void change_bytes(device uchar4 *x [[buffer(0)]], constant R &r [[buffer(1)]], uint i [[thread_position_in_grid]]) { uint v = value(r.round, i); x[i].x = uchar(v); x[i].y = uchar(v >> 8); x[i].z = uchar(v >> 16); x[i].w = uchar(v >> 24); }\n"
"kernel void grow(device const uint *x [[buffer(0)]], device uint *y [[buffer(2)]], uint i [[thread_position_in_grid]]) { y[i] = x[i] + 1000003u; }\n"
"kernel void look(device const uint *x [[buffer(0)]], constant R &r [[buffer(1)]], device uint *y [[buffer(2)]], uint i [[thread_position_in_grid]]) { uint s = 0; for (uint n = 0; n < 4; ++n) s = s * 31u + x[(i + n * 5) & r.mask]; y[r.at + i] = s; }\n"
"kernel void look_bytes(device const uchar *x [[buffer(0)]], constant R &r [[buffer(1)]], device uint *y [[buffer(2)]], uint i [[thread_position_in_grid]]) { uint s = 0; for (uint n = 0; n < 4; ++n) { uint k = ((i + n * 5) & r.mask) * 4; s = s * 31u + (uint(x[k]) | uint(x[k + 1]) << 8 | uint(x[k + 2]) << 16 | uint(x[k + 3]) << 24); } y[r.at + i] = s; }\n"
"struct V { float4 p [[position]]; float size [[point_size]]; };\n"
"vertex V points(uint i [[vertex_id]], constant R &r [[buffer(1)]]) { V v; uint w = 64; v.p = float4((float(i % w) + 0.5) / w * 2 - 1, 1 - (float(i / w) + 0.5) / w * 2, 0, 1); v.size = 1; return v; }\n"
"fragment float4 drawn(V v [[stage_in]], device uint *x [[buffer(0)]], constant R &r [[buffer(1)]]) { uint i = uint(v.p.y) * 64 + uint(v.p.x); x[i] = value(r.round, i); return 0; }\n";
struct R { uint32_t round, mask, at; };
static id<MTLComputePipelineState> pipe(NSString *n) { NSError *e = nil; id<MTLComputePipelineState> p = [D newComputePipelineStateWithFunction:[L newFunctionWithName:n] error:&e]; if (!p) { printf("%s: %s\n", n.UTF8String, e.localizedDescription.UTF8String); exit(2); } return p; }
static void run(id<MTLComputeCommandEncoder> e, id<MTLComputePipelineState> p, id<MTLBuffer> x, id<MTLBuffer> y, R r, uint32_t threads) {
    [e setComputePipelineState:p]; [e setBuffer:x offset:0 atIndex:0]; [e setBytes:&r length:sizeof r atIndex:1]; if (y) [e setBuffer:y offset:0 atIndex:2];
    [e dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}
static uint32_t value(uint32_t round, uint32_t i) { return round * 1000003u + i * 7u; }
enum Way { kSerial, kScopeBarrier, kNamedBarrier, kOwnEncoders, kOwnCommands, kBlitCopy, kBlitFill, kAtomics, kBytes, kCpu, kFragment, kFence, kInPlace, kWays };
static const char *kNames[] = {"one encoder, in order", "side by side, barrier for all buffers", "side by side, barrier for this buffer", "an encoder each", "a command buffer each", "changed by a copy", "changed by a fill",
    "changed by atomics", "changed byte by byte", "changed by the processor", "changed by a fragment shader", "an untracked buffer and a fence", "one buffer bound twice, each thread its own place"};
int main(int argc, char **argv) { @autoreleasepool {
    const char *part = argc > 1 ? argv[1] : ""; D = MTLCreateSystemDefaultDevice(); Q = [D newCommandQueue]; NSError *e = nil;
    L = [D newLibraryWithSource:kSource options:nil error:&e]; if (!L) { printf("%s\n", e.localizedDescription.UTF8String); return 2; }
    id<MTLComputePipelineState> change = pipe(@"change"), changeAtomic = pipe(@"change_atomic"), changeBytes = pipe(@"change_bytes"), look = pipe(@"look"), lookBytes = pipe(@"look_bytes"), grow = pipe(@"grow");
    MTLRenderPipelineDescriptor *rd = [MTLRenderPipelineDescriptor new]; rd.vertexFunction = [L newFunctionWithName:@"points"]; rd.fragmentFunction = [L newFunctionWithName:@"drawn"]; rd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    id<MTLRenderPipelineState> draw = [D newRenderPipelineStateWithDescriptor:rd error:&e]; if (!draw) { printf("%s\n", e.localizedDescription.UTF8String); return 2; }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:64 height:64 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate; id<MTLTexture> target = [D newTextureWithDescriptor:td];
    int bad = 0, cases = 0;
    for (uint32_t count : {4096u, 65536u, 1048576u}) for (int way = 0; way < kWays; ++way) for (int bytes = 0; bytes < 2; ++bytes) {
        char name[160]; snprintf(name, sizeof name, "%s, %u KB%s", kNames[way], count / 256, bytes ? ", read as bytes" : "");
        if (*part && !strstr(name, part)) continue;
        if (way == kFragment && count != 4096u) continue;
        const uint32_t rounds = count > 65536u ? 12 : 48;
        const MTLResourceOptions own = way == kFence ? MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked : MTLResourceStorageModeShared;
        id<MTLBuffer> x = [D newBufferWithLength:count * 4 options:own], y = [D newBufferWithLength:count * 4 * rounds options:MTLResourceStorageModeShared], from = [D newBufferWithLength:count * 4 options:MTLResourceStorageModeShared];
        id<MTLFence> fence = [D newFence]; id<MTLComputePipelineState> eye = bytes ? lookBytes : look;
        for (uint32_t i = 0; i < count; ++i) ((uint32_t *)x.contents)[i] = value(0, i);
        id<MTLCommandBuffer> c = [Q commandBuffer]; id<MTLComputeCommandEncoder> one = nil;
        const bool together = way == kSerial || way == kScopeBarrier || way == kNamedBarrier || way == kAtomics || way == kBytes || way == kInPlace;
        const auto encoder = [&]() { return [c computeCommandEncoderWithDispatchType:way == kScopeBarrier || way == kNamedBarrier ? MTLDispatchTypeConcurrent : MTLDispatchTypeSerial]; };
        const auto wall = [&](id<MTLComputeCommandEncoder> k) { if (way == kScopeBarrier) [k memoryBarrierWithScope:MTLBarrierScopeBuffers]; if (way == kNamedBarrier) { id<MTLResource> list[] = {x}; [k memoryBarrierWithResources:list count:1]; } };
        if (together) one = encoder();
        for (uint32_t r = 0; r < rounds; ++r) {
            const R p{r, count - 1, r * count};
            // Change. Round 0 finds what the processor wrote.
            if (r) switch (way) {
                case kInPlace: [one setBuffer:x offset:0 atIndex:2]; [one setComputePipelineState:grow]; [one setBuffer:x offset:0 atIndex:0]; [one dispatchThreads:MTLSizeMake(count, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; break;
                case kBlitCopy: { id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; run(k, change, from, nil, p, count); [k endEncoding];
                    id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromBuffer:from sourceOffset:0 toBuffer:x destinationOffset:0 size:count * 4]; [b endEncoding]; break; }
                case kBlitFill: { id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b fillBuffer:x range:NSMakeRange(0, count * 4) value:uint8_t(r * 5 + 1)]; [b endEncoding]; break; }
                case kCpu: [c commit]; [c waitUntilCompleted]; for (uint32_t i = 0; i < count; ++i) ((uint32_t *)x.contents)[i] = value(r, i); c = [Q commandBuffer]; break;
                case kFragment: { MTLRenderPassDescriptor *pd = [MTLRenderPassDescriptor new]; pd.colorAttachments[0].texture = target; pd.colorAttachments[0].loadAction = MTLLoadActionClear; id<MTLRenderCommandEncoder> k = [c renderCommandEncoderWithDescriptor:pd];
                    [k setRenderPipelineState:draw]; [k setFragmentBuffer:x offset:0 atIndex:0]; [k setFragmentBytes:&p length:sizeof p atIndex:1]; [k setVertexBytes:&p length:sizeof p atIndex:1]; [k drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:4096]; [k endEncoding]; break; }
                default: { if (way == kOwnCommands) { [c commit]; c = [Q commandBuffer]; } id<MTLComputeCommandEncoder> k = one ?: encoder(); if (way == kFence) [k waitForFence:fence]; wall(k);
                    run(k, way == kAtomics ? changeAtomic : way == kBytes ? changeBytes : change, x, nil, p, count); wall(k); if (way == kFence) [k updateFence:fence]; if (!one) [k endEncoding]; if (way == kOwnCommands) { [c commit]; c = [Q commandBuffer]; } }
            }
            id<MTLComputeCommandEncoder> k = one ?: encoder(); if (way == kFence) [k waitForFence:fence]; run(k, eye, x, y, p, count); if (way == kFence) [k updateFence:fence]; if (!one) [k endEncoding];
        }
        if (one) [one endEncoding]; [c commit]; [c waitUntilCompleted];
        uint64_t old = 0; const uint32_t *got = (const uint32_t *)y.contents;
        for (uint32_t r = 0; r < rounds; ++r) for (uint32_t i = 0; i < count; ++i) {
            uint32_t s = 0; for (uint32_t n = 0; n < 4; ++n) { const uint32_t at = (i + n * 5) & (count - 1); s = s * 31u + (way == kBlitFill && r ? uint8_t(r * 5 + 1) * 0x01010101u : way == kInPlace ? value(0, at) + r * 1000003u : value(r, at)); }
            old += got[r * count + i] != s;
        }
        ++cases; bad += old != 0; if (old || c.error) printf("%s: %llu of %llu numbers old %s\n", name, old, (uint64_t)rounds * count, c.error ? c.error.localizedDescription.UTF8String : "");
    }
    printf("%s: %d of %d cases read old numbers\n", D.name.UTF8String, bad, cases); return bad ? 1 : 0;
} }
