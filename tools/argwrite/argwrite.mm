// argwrite.mm: a shader may write into its argument buffer. A struct in a `device` buffer that holds pointers, textures and samplers beside plain numbers is an
// argument buffer, and a renderer that lets the graphics chip do its own bookkeeping counts in it (atomics), keeps results in it, or fills in the next one.
// Each case runs with threads 0 to 63 and is compared with what it must give. Prints the wrong ones; exit 1 if there is one.
//   xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o argwrite argwrite.mm
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstring>
#include <functional>
#include <vector>

static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
struct Args { device uint *p; texture2d<float> t; sampler s; atomic_uint n; uint x; array<texture2d<float>, 4> many; uint v[64]; };
#define A device Args &a [[buffer(0)]], uint i [[thread_position_in_grid]]
#define T(x) uint((x) * 255.0f + 0.5f)
kernel void store(A) { a.v[i] = i * 3 + 1; }
kernel void storeBoth(A) { a.v[i] = i + 5; a.p[i] = i + 7; }
kernel void counter(A) { uint k = atomic_fetch_add_explicit(&a.n, 1, memory_order_relaxed); a.p[k & 63] = 9; }
kernel void largest(A) { atomic_fetch_max_explicit(&a.n, i * 2, memory_order_relaxed); }
kernel void exchange(A) { uint e = 0; if (atomic_compare_exchange_weak_explicit(&a.n, &e, i + 1, memory_order_relaxed, memory_order_relaxed)) a.x = i + 1; }
kernel void atomicStore(A) { if (i == 11) atomic_store_explicit(&a.n, 77, memory_order_relaxed); }
kernel void atomicLoad(A) { a.p[i] = atomic_load_explicit(&a.n, memory_order_relaxed) + i; }
kernel void picture(A) { a.v[i] = T(a.t.read(uint2(i & 7, i >> 3)).x); }
kernel void sampled(A) { a.v[i] = T(a.t.sample(a.s, (float2(i & 7, i >> 3) + 0.5f) / 8).x); }
kernel void oneOfMany(A) { a.v[i] = T(a.many[i & 3].read(uint2(i >> 2 & 7, 1)).x); }
[[gnu::noinline]] static void deeper(device Args *a, uint i) { a->v[i] += a->p[i]; }
kernel void byFunction(A) { deeper(&a, i); }
kernel void copyPart(A) { a.v[i] = a.v[i] + a.x; }
kernel void fillNext(device Args &a [[buffer(0)]], device Args *next [[buffer(1)]], uint i [[thread_position_in_grid]]) { if (i == 0) { next->p = a.p + 32; next->t = a.many[2]; next->x = 40; } }
kernel void useNext(constant Args &a [[buffer(0)]], uint i [[thread_position_in_grid]]) { if (i < 32) a.p[i] = a.x + T(a.t.read(uint2(i & 7, 0)).x); }
kernel void onlyRead(A) { a.p[i] = a.x + a.v[i]; }
)";

struct Args {uint64_t p; MTLResourceID t, s; uint32_t n, x; MTLResourceID many[4]; uint32_t v[64];};
static uint8_t texel(unsigned which, unsigned x, unsigned y) {return uint8_t(which * 50 + y * 8 + x);}

int main()
{
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:kSource options:nil error:&error];
        if (!library) return fprintf(stderr, "%s\n", error.localizedDescription.UTF8String), 2;
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLBuffer> out = [device newBufferWithLength:256 options:MTLResourceStorageModeShared], args[2];
        for (auto &a : args) a = [device newBufferWithLength:sizeof(Args) options:MTLResourceStorageModeShared];
        NSMutableArray<id<MTLTexture>> *pictures = [NSMutableArray array];
        for (unsigned n = 0; n < 5; ++n) {
            MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:8 height:8 mipmapped:NO];
            id<MTLTexture> t = [device newTextureWithDescriptor:d];
            uint8_t bytes[64];
            for (unsigned i = 0; i < 64; ++i) bytes[i] = texel(n, i & 7, i >> 3);
            [t replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:bytes bytesPerRow:8];
            [pictures addObject:t];
        }
        MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
        sd.supportArgumentBuffers = YES;
        id<MTLSamplerState> sampler = [device newSamplerStateWithDescriptor:sd];
        Args *a = (Args *)args[0].contents, *b = (Args *)args[1].contents;
        uint32_t *p = (uint32_t *)out.contents;
        unsigned wrong = 0, cases = 0;
        const auto test = [&](const char *name, uint32_t n, std::vector<const char *> kernels, std::function<bool(unsigned)> right) {
            ++cases;
            *a = {out.gpuAddress, pictures[4].gpuResourceID, sampler.gpuResourceID, n, 100, {}, {}};
            for (unsigned k = 0; k < 4; ++k) a->many[k] = pictures[k].gpuResourceID;
            for (unsigned i = 0; i < 64; ++i) a->v[i] = 1000 + i, p[i] = 2000 + i;
            memset(b, 0, sizeof *b);
            id<MTLCommandBuffer> work = [queue commandBuffer];
            for (const char *kernel : kernels) {
                NSError *why = nil;
                id<MTLComputePipelineState> pipeline = [device newComputePipelineStateWithFunction:[library newFunctionWithName:@(kernel)] error:&why];
                if (!pipeline) {++wrong, printf("%-12s refused: %.120s\n", name, why.localizedDescription.UTF8String); return;}
                id<MTLComputeCommandEncoder> e = [work computeCommandEncoder];
                [e setComputePipelineState:pipeline];
                [e setBuffer:args[!strcmp(kernel, "useNext")] offset:0 atIndex:0];
                [e setBuffer:args[1] offset:0 atIndex:1];
                [e useResource:out usage:MTLResourceUsageRead | MTLResourceUsageWrite];
                for (id<MTLTexture> t in pictures) [e useResource:t usage:MTLResourceUsageRead];
                [e dispatchThreads:MTLSizeMake(64, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                [e endEncoding];
            }
            [work commit];
            [work waitUntilCompleted];
            unsigned bad = 0, first = 0;
            for (unsigned i = 64; i-- > 0;) if (!right(i)) ++bad, first = i;
            const bool pointers = a->p == out.gpuAddress && a->t._impl == pictures[4].gpuResourceID._impl;
            if (bad || work.error || !pointers) ++wrong, printf("%-12s %u of 64 wrong, the first at %u: v %u, p %u, n %u, x %u%s%s\n", name, bad, first, a->v[first], p[first], a->n, a->x,
                                                                pointers ? "" : "; ITS POINTERS ARE GONE", work.error ? "; the work failed" : "");
        };
        test("store", 0, {"store"}, [&](unsigned i) {return a->v[i] == i * 3 + 1 && a->x == 100;});
        test("storeBoth", 0, {"storeBoth"}, [&](unsigned i) {return a->v[i] == i + 5 && p[i] == i + 7;});
        test("counter", 0, {"counter"}, [&](unsigned i) {return a->n == 64 && p[i] == 9;});
        test("largest", 5, {"largest"}, [&](unsigned) {return a->n == 126;});
        test("exchange", 0, {"exchange"}, [&](unsigned) {return a->n > 0 && a->n <= 64 && a->x == a->n;});
        test("atomicStore", 1, {"atomicStore"}, [&](unsigned) {return a->n == 77;});
        test("atomicLoad", 31, {"atomicLoad"}, [&](unsigned i) {return p[i] == 31 + i;});
        test("picture", 0, {"picture"}, [&](unsigned i) {return a->v[i] == texel(4, i & 7, i >> 3);});
        test("sampled", 0, {"sampled"}, [&](unsigned i) {return a->v[i] == texel(4, i & 7, i >> 3);});
        test("oneOfMany", 0, {"oneOfMany"}, [&](unsigned i) {return a->v[i] == texel(i & 3, i >> 2 & 7, 1);});
        test("byFunction", 0, {"byFunction"}, [&](unsigned i) {return a->v[i] == 3000 + 2 * i;});
        test("copyPart", 0, {"copyPart"}, [&](unsigned i) {return a->v[i] == 1100 + i;});
        test("twice", 0, {"copyPart", "copyPart"}, [&](unsigned i) {return a->v[i] == 1200 + i;});
        test("thenRead", 0, {"store", "onlyRead"}, [&](unsigned i) {return p[i] == 100 + i * 3 + 1;});
        test("fillNext", 0, {"fillNext", "useNext"}, [&](unsigned i) {return p[i] == (i < 32 ? 2000 + i : 40 + texel(2, i & 7, 0)) && b->x == 40;});
        test("onlyRead", 0, {"onlyRead"}, [&](unsigned i) {return p[i] == 1100 + i;});
        printf("%s: %u of %u cases wrong\n", device.name.UTF8String, wrong, cases);
        return wrong ? 1 : 0;
    }
}
