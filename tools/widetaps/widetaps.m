// widetaps [ROUNDS]: how long blurs with many texels take, and a sum over the picture, to compare two shader compilers (tools/live/trydriver.sh 'BOTH: ./widetaps').
// "taps N": one compute program that reads N texels of a row first and then adds them in pairs, the first to the last, with one weight for both: what a symmetric
// blur becomes. A compiler that keeps to that order holds all N texels at once and has registers for a quarter of them. "Apple, sigma S": MPSImageGaussianBlur.
// Build: xcrun clang -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -framework MetalPerformanceShaders -o widetaps widetaps.m
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
enum { W = 256, H = 256 };
static int less(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static id<MTLTexture> picture(id<MTLDevice> d) {
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:W height:H mipmapped:NO];
    t.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; t.storageMode = MTLStorageModeShared; return [d newTextureWithDescriptor:t]; }
static uint64_t sum(id<MTLTexture> t) { static uint16_t px[W * H * 4]; [t getBytes:px bytesPerRow:W * 8 fromRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0];
    uint64_t s = 14695981039346656037ull; for (unsigned i = 0; i < W * H * 4; ++i) s = (s ^ px[i]) * 1099511628211ull; return s; }
int main(int c, char **v) { @autoreleasepool {
    int rounds = c > 1 ? atoi(v[1]) : 15; if (rounds < 1 || rounds > 99) rounds = 15;
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLTexture> in = picture(d), out = picture(d);
    static __fp16 px[W * H * 4]; for (unsigned i = 0; i < W * H * 4; ++i) px[i] = (__fp16)((i * 2654435761u >> 20) % 1000 / 1000.f);
    [in replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:px bytesPerRow:W * 8];
    double ms[99]; const int taps[] = {9, 17, 33, 65, 129, 243}; const float sigma[] = {2, 6, 15, 30};
    for (unsigned n = 0; n < 10; ++n) { id<MTLComputePipelineState> p = nil; MPSImageGaussianBlur *blur = nil; char name[40];
        if (n < 6) { int N = taps[n]; snprintf(name, sizeof name, "taps %d", N);
            NSMutableString *s = [NSMutableString stringWithString:@"#include <metal_stdlib>\nusing namespace metal;\nkernel void blur(texture2d<float, access::sample> in [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant float *w [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {\n constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);\n float2 p = float2(at) + 0.5f; float4 sum = 0;\n"];
            for (int i = 0; i < N; ++i) [s appendFormat:@" float4 t%d = in.sample(s, p + float2(%d.25f, 0));\n", i, i - N / 2];
            for (int i = 0; i < N / 2; ++i) [s appendFormat:@" sum += (t%d + t%d) * w[%d];\n", i, N - 1 - i, i];
            [s appendFormat:@" out.write(sum + t%d * w[%d], at);\n}\n", N / 2, N / 2];
            NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:s options:nil error:&e]; p = l ? [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"blur"] error:&e] : nil;
            if (!p) { printf("%-16s no program: %s\n", name, e.localizedDescription.UTF8String); continue; }
        } else { blur = [[MPSImageGaussianBlur alloc] initWithDevice:d sigma:sigma[n - 6]]; blur.edgeMode = MPSImageEdgeModeClamp; snprintf(name, sizeof name, "Apple, sigma %.0f", sigma[n - 6]); }
        float w[256]; for (int i = 0; i < 256; ++i) w[i] = (float)(i + 1) / 4000; BOOL bad = NO;
        int times = 1;                                          // so many passes to a job that it takes 10 ms: the GPU's clock follows the load
        for (int r = -8; r < rounds; ++r) @autoreleasepool { id<MTLCommandBuffer> k = [q commandBuffer];
            for (int i = 0; i < times; ++i) if (blur) [blur encodeToCommandBuffer:k sourceTexture:in destinationTexture:out];
            else { id<MTLComputeCommandEncoder> e = [k computeCommandEncoder]; [e setComputePipelineState:p]; [e setTexture:in atIndex:0]; [e setTexture:out atIndex:1]; [e setBytes:w length:sizeof w atIndex:0];
                   [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)]; [e endEncoding]; }
            [k commit]; [k waitUntilCompleted]; if (k.error) bad = YES; double took = (k.GPUEndTime - k.GPUStartTime) * 1e3;
            if (r >= 0) ms[r] = took / times; else if (took < 10 && times < 500) times = MIN(500, times * (took > 1 ? 10 / took + 1 : 10)); }
        qsort(ms, rounds, sizeof *ms, less); printf("%-16s %8.3f ms (%.3f to %.3f)  picture %016llx%s\n", name, ms[rounds / 2], ms[0], ms[rounds - 1], sum(out), bad ? "  AN ERROR" : ""); }
} return 0; }
