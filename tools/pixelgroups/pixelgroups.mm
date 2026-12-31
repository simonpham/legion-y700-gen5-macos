// tools/pixelgroups: quad and SIMD-group functions in fragment programs, where some threads are helpers beside the triangle or have been discarded. grouptest does the
// same for compute programs. Quads are the same 2 x 2 pixels on every chip, so their pictures are compared with another machine's; which pixels share a SIMD group is
// the chip's own choice, so those programs check themselves and draw 1 where they are right.
// The triangles do not overlap: an M1 does not draw what is hidden, and its pixels there are helpers.
//   pixelgroups OUT        draws every case and writes the pictures to OUT; a line for each SIMD case that is wrong
//   pixelgroups compare A B
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o pixelgroups pixelgroups.mm && codesign -s - -f pixelgroups
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <string>
#include <vector>
struct Case { const char *name, *body; bool self; };
// x: a number for each pixel, l: its lane in the quad, h: a helper, q.y: 1 at run time.
static const std::vector<Case> kCases = {
    {"quad helpers", "r = quad_sum(h ? 0u : 1u);", false}, {"quad active", "r = quad_sum(1u);", false}, {"quad_sum", "r = quad_sum(x);", false}, {"quad_product", "r = quad_product(x & 7 | 1);", false},
    {"quad_max", "r = quad_max(x);", false}, {"quad_min", "r = quad_min(x);", false}, {"quad_or", "r = quad_or(x);", false}, {"quad_xor", "r = quad_xor(x);", false}, {"quad_and", "r = quad_and(x | 0xf0);", false},
    {"quad_sum, floats", "r = uint(quad_sum(float(x) * 0.5f) * 2);", false}, {"quad_prefix_inclusive_sum", "r = quad_prefix_inclusive_sum(x);", false}, {"quad_prefix_exclusive_sum", "r = quad_prefix_exclusive_sum(x);", false},
    {"quad_broadcast 0", "r = quad_broadcast(x, 0);", false}, {"quad_broadcast 3", "r = quad_broadcast(x, 3);", false}, {"quad_shuffle, own index", "r = quad_shuffle(x, ushort((l * 3 + 1) & 3));", false}, {"quad_shuffle_xor 1", "r = quad_shuffle_xor(x, 1);", false},
    {"quad_shuffle_rotate_up 1", "r = quad_shuffle_rotate_up(x, 1);", false}, {"quad_all, quad_any", "r = uint(quad_all(x & 1)) + uint(quad_any((x & 7) == 3)) * 2;", false},
    {"quad_sum in a branch", "if (x & 2) r = quad_sum(x); else r = 7;", false}, {"quad_max in a branch", "if (l != 2) r = quad_max(x); else r = quad_max(x + 1000);", false},
    {"quad_sum after discard", "if ((x & 5) == 1) discard_fragment(); r = quad_sum(x);", false}, {"derivative of a quad_sum", "r = uint(abs(dfdx(float(quad_sum(x) + x))));", false},
    {"simd_broadcast_first, turns", "uint w = x % 6, n = 0; for (; n < 80; ++n) { if (simd_broadcast_first(w) == w) { r = w; break; } } r = r == x % 6 && n < 80;", true},
    {"turns, a texture each", "uint w = x % 6; float f = -1; for (uint n = 0; n < 80; ++n) { uint one = simd_broadcast_first(w); if (one == w) { f = t.read(uint2(one, 0)).x; break; } } r = f == float(w + 1);", true},
    {"turns, a texture each, sampled", "uint w = x % 6; float f = -1; for (uint n = 0; n < 80; ++n) { uint one = simd_broadcast_first(w); if (one == w) { f = t.sample(s, float2((one + 0.5f) / 8, 0.5f), level(0)).x; break; } } r = f == float(w + 1);", true},
    {"turns, a buffer each", "uint w = x % 6, f = 0; for (uint n = 0; n < 80; ++n) { uint one = simd_broadcast_first(w); if (one == w) { f = b[one * 4]; break; } } r = f == w * 4 + 100;", true},
    {"simd_sum of 1", "uint n = simd_sum(1u); r = n >= 1 && n <= 128 && simd_max(n) == n && simd_min(n) == n;", true}, {"simd_max", "uint m = simd_max(x); r = m >= x && simd_any(m == x) && simd_all(m >= x);", true},
    {"helpers count in a SIMD group", "r = simd_sum(h ? 1u : 0u) >= quad_sum(h ? 1u : 0u) && simd_sum(1u) >= quad_sum(1u);", true}, {"a SIMD group's largest, helpers too", "r = simd_max(x + (h ? 5000 : 0)) >= quad_max(x + (h ? 5000 : 0));", true},
    {"simd_sum alone, whole quads", "r = simd_sum(1u) % 4 == 0;", true},
    {"simd_min in a branch", "if (x & 1) { uint m = simd_min(x); r = m <= x && (m & 1) && simd_any(m == x); } else { uint m = simd_min(x); r = m <= x && !(m & 1) && simd_any(m == x); }", true},
    {"simd_prefix_exclusive_sum", "uint at = simd_prefix_exclusive_sum(1u), n = simd_sum(1u); r = at < n && simd_max(at) == n - 1 && simd_sum(at) == n * (n - 1) / 2;", true},
    {"simd_shuffle, own lane", "r = simd_shuffle(x, ushort(i)) == x;", true}, {"simd_shuffle_xor and back", "uint a = simd_shuffle_xor(x, 1), o = simd_shuffle_xor(1u, 1); r = o != 1 || simd_shuffle_xor(a, 1) == x;", true},
    {"simd_or, simd_and", "r = (simd_or(x) & x) == x && (simd_and(x) | x) == x;", true}, {"simd_ballot", "ulong v = ulong(simd_vote::vote_t(simd_ballot(x & 1))); r = ((v >> i) & 1) == (x & 1);", true},
};
static NSDictionary *read(const char *path) { return [NSDictionary dictionaryWithContentsOfFile:@(path)]; }
int main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc == 4 && !strcmp(argv[1], "compare")) {
            NSDictionary *a = read(argv[2]), *b = read(argv[3]); int off = 0, all = 0;
            for (auto &c : kCases) { if (c.self) continue; ++all; NSData *x = a[@(c.name)], *y = b[@(c.name)]; if (x.length && x.length == y.length && !memcmp(x.bytes, y.bytes, x.length)) continue;
                const uint32_t *p = (const uint32_t *)x.bytes, *q = (const uint32_t *)y.bytes; size_t n = 0, first = 0; for (size_t i = 0; i < std::min(x.length, y.length) / 4; ++i) if (p[i] != q[i] && !n++) first = i;
                ++off; printf("%s: %zu pixels differ, the first at %zu %zu: %u and %u\n", c.name, n, first % 64, first / 64, n ? p[first] : 0, n ? q[first] : 0); }
            printf("%d of %d quad cases differ\n", off, all); return off > 0;
        }
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; NSMutableDictionary *out = [NSMutableDictionary dictionary]; int bad = 0, all = 0; const uint32_t side = 64;
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:8 height:1 mipmapped:NO]; id<MTLTexture> list = [dev newTextureWithDescriptor:t]; const float v[] = {1, 2, 3, 4, 5, 6, 7, 8}; [list replaceRegion:MTLRegionMake2D(0, 0, 8, 1) mipmapLevel:0 withBytes:v bytesPerRow:32];
        uint32_t numbers[64]; for (uint32_t i = 0; i < 64; ++i) numbers[i] = i + 100; id<MTLBuffer> many = [dev newBufferWithBytes:numbers length:sizeof numbers options:0];
        for (auto &c : kCases) @autoreleasepool {
            ++all; NSError *err = nil; const std::string s = std::string("#include <metal_stdlib>\nusing namespace metal;\nconstexpr sampler s(filter::nearest);\nstruct V { float4 at [[position]]; uint own [[flat]]; };\n"
                "vertex V v(uint n [[vertex_id]], uint i [[instance_id]]) { float2 c = float2(i % 9, i / 9) * 7.3f + float2(n == 1 ? 6.9f : 0.4f, n == 2 ? 6.7f : 0.3f); return {float4(c / 32 - 1, 0, 1), i}; }\n"
                "fragment uint f(V in [[stage_in]], uint i [[thread_index_in_simdgroup]], uint l [[thread_index_in_quadgroup]], texture2d<float> t [[texture(0)]], const device uint *b [[buffer(0)]], constant uint4 &q [[buffer(1)]]) {\n"
                "  bool h = simd_is_helper_thread(); uint2 p = uint2(in.at.xy); uint x = (p.x * 5 + p.y * 11 + in.own * 3) * q.y; uint r = 0; ") + c.body + "\n return r + 1; }\n";
            id<MTLLibrary> lib = [dev newLibraryWithSource:@(s.c_str()) options:nil error:&err]; MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"v"]; d.fragmentFunction = [lib newFunctionWithName:@"f"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatR32Uint;
            id<MTLRenderPipelineState> p = lib ? [dev newRenderPipelineStateWithDescriptor:d error:&err] : nil; if (!p) { ++bad; printf("%s: %s\n", c.name, [err.localizedDescription UTF8String]); continue; }
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:side height:side mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModeShared; id<MTLTexture> to = [dev newTextureWithDescriptor:td];
            MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.colorAttachments[0].texture = to; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore; const uint32_t q[] = {0, 1, 0, 0};
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:r]; [e setRenderPipelineState:p]; [e setFragmentTexture:list atIndex:0]; [e setFragmentBuffer:many offset:0 atIndex:0]; [e setFragmentBytes:q length:16 atIndex:1];
            [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:81]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { ++bad; printf("%s: %s\n", c.name, cb.error.localizedDescription.UTF8String); continue; }
            NSMutableData *got = [NSMutableData dataWithLength:side * side * 4]; [to getBytes:got.mutableBytes bytesPerRow:side * 4 fromRegion:MTLRegionMake2D(0, 0, side, side) mipmapLevel:0]; out[@(c.name)] = got; if (!c.self) continue;
            size_t drawn = 0, wrong = 0; for (uint32_t k = 0; k < side * side; ++k) { const uint32_t g = ((const uint32_t *)got.bytes)[k]; drawn += g != 0; wrong += g != 0 && g != 2; } if (wrong || !drawn) { ++bad; printf("%s: %zu of %zu pixels wrong\n", c.name, wrong, drawn); }
        }
        if (argc > 1) [out writeToFile:@(argv[1]) atomically:YES]; printf("%s: %d of %d cases wrong\n", dev.name.UTF8String, bad, all); return bad > 0;
    }
}
