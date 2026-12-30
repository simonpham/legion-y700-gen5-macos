// tools/threadtest [SECONDS [queues|one|parallel THREADS [DRAWS]]]: several threads of one program draw at the same time, as the big game engines do. Three ways:
//   queues    every thread has its own queue, command buffers and picture
//   one queue every thread has its own command buffers and picture, all go into one queue
//   parallel  one pass, whose parts the threads encode at the same time (MTLParallelRenderCommandEncoder); their order counts, the parts blend
// Three pictures are under way at a time. Those of every eighth round are compared with the same work from one thread. A line each: command buffers a
// second, draws a second, processor time a draw.
#import <Metal/Metal.h>
#include <dispatch/dispatch.h>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <thread>
#include <vector>

static const NSUInteger kSide = 256;
static NSUInteger kDraws = 400;
static id<MTLDevice> gDevice;
static id<MTLRenderPipelineState> gStates[4];
static id<MTLBuffer> gPlaces;
static id<MTLTexture> gGrain;
static std::atomic<int> gWrong{0};

static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "struct Out { float4 p [[position]]; float4 c; float2 t; };\n"
    "vertex Out vs(uint i [[vertex_id]], constant float4 *place [[buffer(0)]], constant uint4 &n [[buffer(1)]]) {\n"
    "  float4 a = place[n.x]; float2 c = float2(i & 1, i >> 1); Out o; o.p = float4(a.xy + c * a.zw, 0, 1); o.t = c;\n"
    "  o.c = float4(float3((uint3(n.y) >> uint3(0, 3, 6)) & 7) / 7, .5); return o; }\n"
    "constant int kind [[function_constant(0)]];\n"
    "fragment float4 fs(Out in [[stage_in]], texture2d<float> grain [[texture(0)]]) {\n"
    "  constexpr sampler s(filter::nearest, address::repeat); float4 c = in.c;\n"
    "  if (kind & 1) c.rgb *= grain.sample(s, in.t).rgb; if (kind & 2) c.rgb = c.bgr; return c; }\n";

static double now() {
    static mach_timebase_info_data_t base;
    if (!base.denom) mach_timebase_info(&base);
    return double(mach_absolute_time()) * base.numer / base.denom / 1e9;
}
static double processor() {
    rusage u;
    getrusage(RUSAGE_SELF, &u);
    return u.ru_utime.tv_sec + u.ru_stime.tv_sec + (u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6;
}
static id<MTLTexture> target() {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:kSide height:kSide mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget;
    td.storageMode = MTLStorageModeShared;
    return [gDevice newTextureWithDescriptor:td];
}
static MTLRenderPassDescriptor *pass(id<MTLTexture> into) {
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = into;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    return rp;
}
static void draws(id<MTLRenderCommandEncoder> enc, unsigned seed, NSUInteger from, NSUInteger to) {
    [enc setVertexBuffer:gPlaces offset:0 atIndex:0];
    [enc setFragmentTexture:gGrain atIndex:0];
    for (NSUInteger i = from; i < to; ++i) {
        const uint32_t n[4] = {uint32_t((i * 7 + seed * 13) % 256), uint32_t(i * 31 + seed * 101), 0, 0};
        [enc setRenderPipelineState:gStates[(i + seed) & 3]];
        [enc setVertexBytes:n length:sizeof n atIndex:1];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    }
}
static std::vector<uint32_t> pixels(id<MTLTexture> t) {
    std::vector<uint32_t> p(kSide * kSide);
    [t getBytes:p.data() bytesPerRow:kSide * 4 fromRegion:MTLRegionMake2D(0, 0, kSide, kSide) mipmapLevel:0];
    return p;
}
static std::vector<uint32_t> alone(id<MTLCommandQueue> queue, unsigned seed) {
    id<MTLTexture> t = target();
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass(t)];
    draws(enc, seed, 0, kDraws);
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    return pixels(t);
}
static void tell(const char *way, unsigned threads, long buffers, double seconds, double used, int wrong, double recording = 0) {
    printf("%-10s %u threads %7.0f buffers/s %9.0f draws/s %6.2f us of a core a draw  ", way, threads, buffers / seconds, buffers * kDraws / seconds,
           used / (buffers * kDraws) * 1e6);
    if (recording > 0) printf("a pass recorded in %5.0f us  ", recording / buffers * 1e6);
    printf("%s\n", wrong ? "PICTURES WRONG" : "right");
    fflush(stdout);
}

static void apart(unsigned threads, double seconds, bool oneQueue) {
    id<MTLCommandQueue> shared = [gDevice newCommandQueue];
    std::vector<std::vector<uint32_t>> want;
    for (unsigned t = 0; t < threads; ++t) want.push_back(alone(shared, t));
    std::atomic<long> buffers{0};
    std::atomic<int> wrong{0};
    std::vector<std::thread> all;
    const double began = now(), used = processor(), until = began + seconds;
    for (unsigned t = 0; t < threads; ++t) all.emplace_back([&, t] {
        id<MTLCommandQueue> queue = oneQueue ? shared : [gDevice newCommandQueue];
        for (int round = 0; now() < until; ++round) @autoreleasepool {
            id<MTLTexture> into[3];
            id<MTLCommandBuffer> last = nil;
            for (int k = 0; k < 3; ++k) {
                into[k] = target();
                last = [queue commandBuffer];
                id<MTLRenderCommandEncoder> enc = [last renderCommandEncoderWithDescriptor:pass(into[k])];
                draws(enc, t, 0, kDraws);
                [enc endEncoding];
                [last commit];
            }
            [last waitUntilCompleted];
            buffers += 3;
            if (last.error) ++wrong;
            for (int k = 0; k < 3; ++k) if (round % 8 == 0 && pixels(into[k]) != want[t]) ++wrong;
        }
    });
    for (auto &t : all) t.join();
    tell(oneQueue ? "one queue" : "queues", threads, buffers, now() - began, processor() - used, wrong);
    gWrong += wrong;
}
static void together(unsigned threads, double seconds) {
    id<MTLCommandQueue> queue = [gDevice newCommandQueue];
    const std::vector<uint32_t> want = alone(queue, 5);
    long buffers = 0;
    int wrong = 0;
    double recording = 0;
    const double began = now(), used = processor(), until = began + seconds;
    for (int round = 0; now() < until; ++round) @autoreleasepool {
        id<MTLTexture> into[3];
        id<MTLCommandBuffer> last = nil;
        for (int k = 0; k < 3; ++k) {
            into[k] = target();
            last = [queue commandBuffer];
            const double start = now();
            id<MTLParallelRenderCommandEncoder> enc = [last parallelRenderCommandEncoderWithDescriptor:pass(into[k])];
            std::vector<id<MTLRenderCommandEncoder>> parts;                          // made in their order, filled in any
            for (unsigned t = 0; t < threads; ++t) parts.push_back([enc renderCommandEncoder]);
            const id<MTLRenderCommandEncoder> *part = parts.data();
            dispatch_apply(threads, DISPATCH_APPLY_AUTO, ^(size_t t) {
                draws(part[t], 5, kDraws * (unsigned)t / threads, kDraws * ((unsigned)t + 1) / threads);
                [part[t] endEncoding];
            });
            [enc endEncoding];
            recording += now() - start;
            [last commit];
        }
        [last waitUntilCompleted];
        buffers += 3;
        if (last.error) ++wrong;
        for (int k = 0; k < 3; ++k) if (round % 8 == 0 && pixels(into[k]) != want) ++wrong;
    }
    tell("parallel", threads, buffers, now() - began, processor() - used, wrong, recording);
    gWrong += wrong;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        const double seconds = argc > 1 ? atof(argv[1]) : 1.5;
        if (argc > 4) kDraws = atoi(argv[4]);
        gDevice = MTLCreateSystemDefaultDevice();
        NSError *error = nil;
        id<MTLLibrary> library = [gDevice newLibraryWithSource:kSource options:nil error:&error];
        if (!library) { printf("library: %s\n", error.localizedDescription.UTF8String); return 1; }
        for (int k = 0; k < 4; ++k) {
            MTLFunctionConstantValues *values = [MTLFunctionConstantValues new];
            [values setConstantValue:&k type:MTLDataTypeInt atIndex:0];
            MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
            pd.vertexFunction = [library newFunctionWithName:@"vs"];
            pd.fragmentFunction = [library newFunctionWithName:@"fs" constantValues:values error:&error];
            pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
            pd.colorAttachments[0].blendingEnabled = YES;
            pd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
            pd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
            gStates[k] = [gDevice newRenderPipelineStateWithDescriptor:pd error:&error];
            if (!gStates[k]) { printf("pipeline: %s\n", error.localizedDescription.UTF8String); return 1; }
        }
        std::vector<float> places(256 * 4);
        srandom(3);
        for (int i = 0; i < 256; ++i) {
            places[i * 4] = (random() % 200) / 100.f - 1.1f;
            places[i * 4 + 1] = (random() % 200) / 100.f - 1.1f;
            places[i * 4 + 2] = .05f + (random() % 40) / 100.f;
            places[i * 4 + 3] = .05f + (random() % 40) / 100.f;
        }
        gPlaces = [gDevice newBufferWithBytes:places.data() length:places.size() * 4 options:MTLResourceStorageModeShared];
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:16 mipmapped:NO];
        gGrain = [gDevice newTextureWithDescriptor:td];
        uint32_t grain[256];
        for (int i = 0; i < 256; ++i) grain[i] = 0xff000000u | uint32_t(random());
        [gGrain replaceRegion:MTLRegionMake2D(0, 0, 16, 16) mipmapLevel:0 withBytes:grain bytesPerRow:64];
        printf("threadtest on %s, %lu draws a command buffer\n", gDevice.name.UTF8String, (unsigned long)kDraws);
        if (argc > 3) {
            const unsigned threads = atoi(argv[3]);
            if (argv[2][0] == 'p') together(threads, seconds); else apart(threads, seconds, argv[2][0] == 'o');
            return gWrong != 0;
        }
        for (unsigned threads : {1u, 2u, 4u, 6u}) apart(threads, seconds, false);
        for (unsigned threads : {2u, 4u, 6u}) apart(threads, seconds, true);
        for (unsigned threads : {1u, 2u, 4u}) together(threads, seconds);
        printf("threadtest: %d wrong\n", gWrong.load());
    }
    return gWrong != 0;
}
