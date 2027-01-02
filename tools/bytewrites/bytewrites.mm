// tools/bytewrites: single bytes written into a buffer in three ways (the plain store, by an address from another buffer, by a texture buffer over the same memory):
// does each arrive, and only it? In order, scattered, and next to bytes that must stay. Then the small cases: bytes, words and reads of one place in one thread,
// three bytes at once, two buffers, offsets, programs that take turns without binding anything again, and bytes written by a drawing. BACKLOG 191.
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o bytewrites bytewrites.mm && codesign -s - -f bytewrites
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <vector>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct Reach { device uchar *bytes; };
struct How { uint count, each, turn, mask, step, first; };
static uint place(constant How &h, uint i) { return (h.first + i * h.turn * h.step) & h.mask; }
kernel void plain(device uchar *b [[buffer(0)]], constant How &h [[buffer(1)]], uint i [[thread_position_in_grid]]) { for (uint n = 0; n < h.each; ++n) { uint k = i * h.each + n; if (k < h.count) b[place(h, k)] = uchar(k * 7 + (k >> 8)); } }
kernel void address(constant Reach &b [[buffer(0)]], constant How &h [[buffer(1)]], uint i [[thread_position_in_grid]]) { for (uint n = 0; n < h.each; ++n) { uint k = i * h.each + n; if (k < h.count) b.bytes[place(h, k)] = uchar(k * 7 + (k >> 8)); } }
kernel void typed(texture_buffer<uint, access::write> b [[texture(0)]], constant How &h [[buffer(1)]], uint i [[thread_position_in_grid]]) { for (uint n = 0; n < h.each; ++n) { uint k = i * h.each + n; if (k < h.count) b.write(uint4((k * 7 + (k >> 8)) & 255), place(h, k)); } }
kernel void over(device uint *w [[buffer(0)]], device uint *back [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    device uchar *b = (device uchar *)w; w[i] = 0x01020304u * (i % 50 + 1); b[i * 4 + (i & 3)] = uchar(i); back[i] = w[i]; b[i * 4 + ((i + 1) & 3)] = uchar(i >> 8); ((device ushort *)w)[i * 2 + ((i >> 1) & 1)] ^= 0x5a5a; back[i] ^= w[i] * 3; }
kernel void threes(device uchar3 *a [[buffer(0)]], device packed_uchar3 *b [[buffer(1)]], uint i [[thread_position_in_grid]]) { a[i] = uchar3(i, i >> 3, i >> 6); b[i] = packed_uchar3(i * 3, i * 5, i * 7); }
kernel void signs(device char *a [[buffer(0)]], device bool *b [[buffer(1)]], uint i [[thread_position_in_grid]]) { a[i] = char(int(i % 300) - 150); b[i] = (i % 7) == 2; }
kernel void left(device uchar *a [[buffer(0)]], device uint *b [[buffer(1)]], uint i [[thread_position_in_grid]]) { a[i] = uchar(a[i] + 1); b[i] += a[i]; }
kernel void right(device uint *a [[buffer(0)]], device uchar *b [[buffer(1)]], uint i [[thread_position_in_grid]]) { b[i * 4 + 2] = uchar(b[i * 4 + 2] + 5); a[i] += 0x00010000u; }
kernel void none(device uint *a [[buffer(0)]], device uint *b [[buffer(1)]], uint i [[thread_position_in_grid]]) { a[i] ^= 0x80u; b[i] ^= 0x8000u; }
struct Far { device uchar *bytes; };
kernel void both(device uchar *a [[buffer(0)]], constant Far &f [[buffer(1)]], uint i [[thread_position_in_grid]]) { a[i] = uchar(i * 3); f.bytes[i] = uchar(i * 11); }
struct Corner { float4 at [[position]]; };
vertex Corner corners(uint i [[vertex_id]], device uchar *seen [[buffer(0)]]) { seen[i] = uchar(40 + i); return {float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1)}; }
fragment float4 points(Corner c [[stage_in]], device uchar *seen [[buffer(0)]]) { uint2 p = uint2(c.at.xy); seen[p.y * 64 + p.x] = uchar(p.x * 3 + p.y * 5); return 0; }
)";
struct How { uint32_t count, each, turn, mask, step, first; };
int main()
{
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSource) options:nil error:&err]; if (!lib) return printf("%s\n", err.localizedDescription.UTF8String), 2;
        const uint32_t size = 1u << 24; id<MTLBuffer> b = [dev newBufferWithLength:size options:MTLResourceStorageModeShared], a = [dev newBufferWithLength:16 options:MTLResourceStorageModeShared]; *(uint64_t *)a.contents = b.gpuAddress;
        id<MTLTexture> t = [b newTextureWithDescriptor:[MTLTextureDescriptor textureBufferDescriptorWithPixelFormat:MTLPixelFormatR8Uint width:size resourceOptions:MTLResourceStorageModeShared usage:MTLTextureUsageShaderWrite] offset:0 bytesPerRow:size];
        printf("texture over the buffer: %s\n", t ? "there" : "NONE");
        const How cases[] = {{size, 8, 1, size - 1, 1, 0}, {size, 8, 40503, size - 1, 1, 0}, {size / 2, 8, 1, size - 1, 2, 1}, {size / 4, 3, 1, size - 1, 4, 3}, {1000003, 1, 1, size - 1, 1, 5}, {size / 2, 8, 40503, size - 1, 2, 0}, {37, 1, 1, size - 1, 1, 77}};
        int wrong = 0;
        for (NSString *name in @[@"plain", @"address", @"typed"]) {
            id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&err]; if (!p) { printf("%s: %s\n", name.UTF8String, err.localizedDescription.UTF8String), ++wrong; continue; }
            for (const How &h : cases) {
                std::vector<uint8_t> want(size); uint8_t *has = (uint8_t *)b.contents; for (uint32_t n = 0; n < size; ++n) want[n] = has[n] = uint8_t(n * 31 + 11);
                for (uint32_t k = 0; k < h.count; ++k) want[(h.first + k * h.turn * h.step) & h.mask] = uint8_t(k * 7 + (k >> 8));
                id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:p]; [e setBuffer:[name isEqual:@"address"] ? a : b offset:0 atIndex:0]; [e setBytes:&h length:sizeof h atIndex:1];
                [e setTexture:t atIndex:0]; [e useResource:b usage:MTLResourceUsageWrite]; [e dispatchThreads:MTLSizeMake((h.count + h.each - 1) / h.each, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
                uint32_t bad = 0, at = 0, still = 0; for (uint32_t n = 0; n < size; ++n) if (has[n] != want[n]) { if (!bad++) at = n; still += has[n] == uint8_t(n * 31 + 11); }
                printf("%-8s count %8u each %u turn %5u step %u first %2u: %s%s", name.UTF8String, h.count, h.each, h.turn, h.step, h.first, bad ? "WRONG" : "right", cb.error ? " (error)" : ""); if (bad) printf(", %u bytes, the first at %u, %u of them never written", bad, at, still); printf("   %.3f ms\n", (cb.GPUEndTime - cb.GPUStartTime) * 1e3); wrong += bad || cb.error;
            }
        }
        // The small cases, 4096 threads each, against the same sums on the processor.
        const uint32_t threads = 4096; auto kernel = [&](const char *name) { id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@(name)] error:&err]; if (!p) printf("%s: %s\n", name, err.localizedDescription.UTF8String); return p; };
        auto fresh = [&](id<MTLBuffer> m, uint32_t seed) { for (uint32_t n = 0; n < m.length; ++n) ((uint8_t *)m.contents)[n] = uint8_t(n * seed + (n >> 7)); };
        auto verdict = [&](const char *name, id<MTLBuffer> m, const std::vector<uint8_t> &want) { uint32_t bad = 0, at = 0; for (uint32_t n = 0; n < want.size(); ++n) if (((uint8_t *)m.contents)[n] != want[n] && !bad++) at = n;
            printf("%-40s %s", name, bad ? "WRONG" : "right"); if (bad) printf(", %u bytes, the first at %u: %u, not %u", bad, at, ((uint8_t *)m.contents)[at], want[at]); printf("\n"); wrong += bad != 0; };
        id<MTLBuffer> m = [dev newBufferWithLength:65536 options:MTLResourceStorageModeShared], o = [dev newBufferWithLength:65536 options:MTLResourceStorageModeShared]; std::vector<uint8_t> wm(65536), wo(65536);
        for (NSUInteger off : {0, 256, 34}) for (const char *name : {"over", "threes", "signs", "both", "turns"}) {
            if (off % 4 && strcmp(name, "signs") && strcmp(name, "both")) continue;
            fresh(m, 31), fresh(o, 17); memcpy(wm.data(), m.contents, 65536), memcpy(wo.data(), o.contents, 65536); uint8_t *a = wm.data() + off, *b = wo.data(); auto word = [](uint8_t *p, uint32_t i) { return (uint32_t *)p + i; };
            id<MTLBuffer> reach = [dev newBufferWithBytes:(uint64_t[]){o.gpuAddress} length:8 options:MTLResourceStorageModeShared];
            auto left = [&] { for (uint32_t i = 0; i < threads; ++i) a[i] += 1, *word(b, i) += a[i]; }; auto right = [&] { for (uint32_t i = 0; i < threads; ++i) b[i * 4 + 2] += 5, *word(a, i) += 0x10000u; }; auto none = [&] { for (uint32_t i = 0; i < threads; ++i) *word(a, i) ^= 0x80u, *word(b, i) ^= 0x8000u; };
            std::vector<const char *> order = {name}; if (!strcmp(name, "turns")) order = {"none", "left", "right", "none", "right", "left", "left", "none"};
            for (const char *k : order) {
                if (!strcmp(k, "over")) for (uint32_t i = 0; i < threads; ++i) { uint32_t *w = word(a, i); uint8_t *c = (uint8_t *)w; *w = 0x01020304u * (i % 50 + 1); c[i & 3] = uint8_t(i); uint32_t was = *w; c[(i + 1) & 3] = uint8_t(i >> 8); ((uint16_t *)w)[(i >> 1) & 1] ^= 0x5a5a; *word(b, i) = was ^ *w * 3; }
                if (!strcmp(k, "threes")) for (uint32_t i = 0; i < threads; ++i) { a[i * 4] = uint8_t(i), a[i * 4 + 1] = uint8_t(i >> 3), a[i * 4 + 2] = uint8_t(i >> 6); b[i * 3] = uint8_t(i * 3), b[i * 3 + 1] = uint8_t(i * 5), b[i * 3 + 2] = uint8_t(i * 7); }
                if (!strcmp(k, "signs")) for (uint32_t i = 0; i < threads; ++i) a[i] = uint8_t(int(i % 300) - 150), b[i] = i % 7 == 2;
                if (!strcmp(k, "both")) for (uint32_t i = 0; i < threads; ++i) a[i] = uint8_t(i * 3), b[i] = uint8_t(i * 11);
                if (!strcmp(k, "left")) left(); if (!strcmp(k, "right")) right(); if (!strcmp(k, "none")) none();
            }
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setBuffer:m offset:off atIndex:0]; [e setBuffer:strcmp(name, "both") ? o : reach offset:0 atIndex:1]; [e useResource:o usage:MTLResourceUsageWrite];
            for (const char *k : order) { id<MTLComputePipelineState> p = kernel(k); if (!p) { ++wrong; continue; } [e setComputePipelineState:p]; [e dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e memoryBarrierWithScope:MTLBarrierScopeBuffers]; }
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) printf("%s\n", cb.error.localizedDescription.UTF8String), ++wrong;
            verdict([NSString stringWithFormat:@"%s, offset %lu, the first buffer", name, (unsigned long)off].UTF8String, m, wm), verdict([NSString stringWithFormat:@"%s, offset %lu, the second", name, (unsigned long)off].UTF8String, o, wo);
        }
        fresh(m, 31), fresh(o, 17); memcpy(wm.data(), m.contents, 65536), memcpy(wo.data(), o.contents, 65536); for (uint32_t n = 0; n < 3; ++n) wo[n] = uint8_t(40 + n); for (uint32_t y = 0; y < 64; ++y) for (uint32_t x = 0; x < 64; ++x) wm[y * 64 + x] = uint8_t(x * 3 + y * 5);
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"corners"], d.fragmentFunction = [lib newFunctionWithName:@"points"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
        id<MTLRenderPipelineState> rp = [dev newRenderPipelineStateWithDescriptor:d error:&err]; if (!rp) printf("drawing: %s\n", err.localizedDescription.UTF8String), ++wrong;
        else {
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:64 height:64 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; MTLRenderPassDescriptor *rd = [MTLRenderPassDescriptor renderPassDescriptor]; rd.colorAttachments[0].texture = [dev newTextureWithDescriptor:td];
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rd]; [e setRenderPipelineState:rp]; [e setVertexBuffer:o offset:0 atIndex:0]; [e setFragmentBuffer:m offset:0 atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; verdict("drawing, by the pixels", m, wm), verdict("drawing, by the corners", o, wo);
        }
        printf("%s: %d wrong\n", dev.name.UTF8String, wrong); return wrong != 0;
    }
}
