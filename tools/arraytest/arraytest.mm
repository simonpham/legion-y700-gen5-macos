// tools/arraytest: programs that pick a texture out of a list at run time and hand it to a function. Every texture holds its own number, so the right answer is
// known without another machine. The later programs carry one texture from one part of a shader to another (item 143). tools/shaderfarm/test.sh compiles the same
// source on the Mac. arraytest [PROGRAM...] [compile]: only these programs; "compile" does not run them. Build: clang++ -arch arm64e -mmacosx-version-min=26.0 -fobjc-arc -framework Foundation -framework Metal arraytest.mm -o arraytest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>

static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
constexpr sampler near(filter::nearest, coord::pixel);

// The texture is loaded in the first part and used in later ones: the compiler has to carry it over.
static __attribute__((noinline)) float later(const thread texture2d<float> &one, const thread texture2d<float> &two, uint steps, float2 at)
{
    texture2d<float> a = one, b = two;
    float sum = 0;
    for (uint n = 0; n < steps; ++n) sum += a.sample(near, at + float2(n & 1, 0)).x;
    if (sum > 1000.0f) sum = 0;
    for (uint n = 0; n < steps; ++n) sum += 100.0f * b.sample(near, at + float2(0, n & 1)).x;
    return sum / float(steps);
}
struct Lists { array<texture2d<float>, 4> y [[id(0)]]; array<texture2d<float>, 4> c [[id(4)]]; };

kernel void lists(array<texture2d<float>, 4> y [[texture(0)]], array<texture2d<float>, 4> c [[texture(4)]], constant uint2 *which [[buffer(0)]],
                  device float *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    out[id] = later(y[which[id].x], c[which[id].x], which[id].y, float2(1.5f));
}
kernel void ahead(array<texture2d<float>, 4> y [[texture(0)]], array<texture2d<float>, 4> c [[texture(4)]], constant uint2 *which [[buffer(0)]],
                  device float *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    const uint i = which[id].x & 1;                             // a step from a place that is itself known only at run time
    const thread texture2d<float> *from = &y[i];
    out[id] = later(from[1], c[i + 1], which[id].y, float2(1.5f));
}
kernel void constantPlace(array<texture2d<float>, 4> y [[texture(0)]], array<texture2d<float>, 4> c [[texture(4)]], constant uint2 *which [[buffer(0)]],
                          device float *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    out[id] = later(y[2], c[3], which[id].y, float2(1.5f));
}
kernel void plain(texture2d<float> one [[texture(2)]], texture2d<float> two [[texture(5)]], constant uint2 *which [[buffer(0)]], device float *out [[buffer(1)]],
                  uint id [[thread_position_in_grid]])
{
    out[id] = later(one, two, which[id].y, float2(1.5f));
}
kernel void inAnIf(array<texture2d<float>, 4> y [[texture(0)]], array<texture2d<float>, 4> c [[texture(4)]], constant uint2 *which [[buffer(0)]],
                   device float *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    texture2d<float> a = y[which[id].x], b = c[which[id].x];
    float v = -1;
    if (which[id].y & 1) v = a.sample(near, float2(1.5f)).x + 100.0f * b.sample(near, float2(1.5f)).x;
    out[id] = v;
}
kernel void choice(array<texture2d<float>, 4> y [[texture(0)]], array<texture2d<float>, 4> c [[texture(4)]], constant uint2 *which [[buffer(0)]],
                   device float *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    texture2d<float> t;
    if (which[id].y > 2) { t = y[which[id].x]; out[id] = 1; } else t = c[which[id].x];
    float sum = 0;
    for (uint n = 0; n < which[id].y; ++n) sum += t.sample(near, float2(1.5f, 1.5f + (n & 1))).x;
    out[id] = sum / float(which[id].y);
}
kernel void changes(array<texture2d<float>, 4> y [[texture(0)]], array<texture2d<float>, 4> c [[texture(4)]], constant uint2 *which [[buffer(0)]],
                    device float *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    texture2d<float> t = y[which[id].x];
    float sum = 0;
    for (uint n = 0; n < which[id].y; ++n) { sum += t.sample(near, float2(1.5f)).x; t = c[(which[id].x + n) & 3]; }
    out[id] = sum;
}
kernel void reading(array<texture2d<float>, 4> y [[texture(0)]], constant uint2 *which [[buffer(0)]], device float *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    texture2d<float> t = y[which[id].x];
    float sum = 0;
    for (uint n = 0; n < which[id].y; ++n) sum += t.read(uint2(n & 3, 1)).x;
    out[id] = sum / float(which[id].y);
}
kernel void writing(array<texture2d<float, access::write>, 4> z [[texture(0)]], constant uint2 *which [[buffer(0)]], uint id [[thread_position_in_grid]])
{
    texture2d<float, access::write> t = z[which[id].x];
    for (uint n = 0; n < which[id].y; ++n) t.write(float4(which[id].x * 10 + n + 1), uint2(n, 3));
}
kernel void argumentBuffer(constant Lists &l [[buffer(2)]], constant uint2 *which [[buffer(0)]], device float *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    texture2d<float> a = l.y[which[id].x], b = l.c[which[id].x];
    out[id] = later(a, b, which[id].y, float2(1.5f));
}
)";

int main(int count, char **words)
{
    @autoreleasepool {
        setvbuf(stdout, nullptr, _IONBF, 0);
        NSMutableArray<NSString *> *only = [NSMutableArray array];
        for (int n = 1; n < count; ++n) [only addObject:@(words[n])];
        const bool run = ![only containsObject:@"compile"];
        [only removeObject:@"compile"];
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:kSource options:nil error:&error];
        printf("library %s\n", library ? "there" : "refused");
        if (!library) return printf("no library: %s\n", error.description.UTF8String), 2;
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLTexture> textures[12];                                // the last four are written by the shader
        for (unsigned n = 0; n < 12; ++n) {
            MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:4 height:4 mipmapped:NO];
            d.usage = MTLTextureUsageShaderRead | (n < 8 ? 0 : MTLTextureUsageShaderWrite);
            textures[n] = [device newTextureWithDescriptor:d];
            float values[16];
            for (float &v : values) v = n < 8 ? float(n + 1) : 0;
            [textures[n] replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:values bytesPerRow:16];
        }
        printf("textures filled\n");
        constexpr unsigned kCount = 16;
        id<MTLBuffer> which = [device newBufferWithLength:8 * kCount options:MTLResourceStorageModeShared], out = [device newBufferWithLength:4 * kCount options:MTLResourceStorageModeShared];
        uint32_t (*w)[2] = (uint32_t (*)[2])which.contents;
        for (unsigned n = 0; n < kCount; ++n) w[n][0] = n & 3, w[n][1] = 1 + n / 4;
        unsigned bad = 0, all = 0;
        for (NSString *name in @[@"lists", @"ahead", @"constantPlace", @"argumentBuffer", @"plain", @"inAnIf", @"choice", @"changes", @"reading", @"writing"]) {
            if (only.count && ![only containsObject:name]) continue;
            printf("%s: compiling\n", name.UTF8String);
            id<MTLFunction> function = [library newFunctionWithName:name];
            id<MTLComputePipelineState> pipeline = [device newComputePipelineStateWithFunction:function error:&error];
            if (!pipeline) { printf("%s: no program: %s\n", name.UTF8String, error.localizedDescription.UTF8String); ++bad; continue; }
            printf("%s: compiled\n", name.UTF8String);
            if (!run) continue;
            memset(out.contents, 0, 4 * kCount);
            id<MTLCommandBuffer> commands = [queue commandBuffer];
            id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
            [encoder setComputePipelineState:pipeline];
            [encoder setBuffer:which offset:0 atIndex:0];
            [encoder setBuffer:out offset:0 atIndex:1];
            if ([name isEqual:@"argumentBuffer"]) {
                id<MTLArgumentEncoder> arguments = [function newArgumentEncoderWithBufferIndex:2];
                id<MTLBuffer> list = [device newBufferWithLength:arguments.encodedLength options:MTLResourceStorageModeShared];
                [arguments setArgumentBuffer:list offset:0];
                for (unsigned n = 0; n < 8; ++n) [arguments setTexture:textures[n] atIndex:n], [encoder useResource:textures[n] usage:MTLResourceUsageRead];
                [encoder setBuffer:list offset:0 atIndex:2];
            } else for (unsigned n = 0; n < 8; ++n) [encoder setTexture:textures[[name isEqual:@"writing"] && n < 4 ? n + 8 : n] atIndex:n];
            [encoder dispatchThreads:MTLSizeMake(kCount, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)];
            [encoder endEncoding];
            printf("%s: handing in\n", name.UTF8String);
            [commands commit];
            printf("%s: handed in\n", name.UTF8String);
            [commands waitUntilCompleted];
            if ([name isEqual:@"writing"]) for (unsigned n = 0; n < kCount; ++n) {
                [textures[8 + (n & 3)] getBytes:(float *)out.contents + n bytesPerRow:16 fromRegion:MTLRegionMake2D(n / 4, 3, 1, 1) mipmapLevel:0];
            }
            unsigned wrong = 0;
            for (unsigned n = 0; n < kCount; ++n) {
                const unsigned i = w[n][0];
                float y, c;
                if ([name isEqual:@"ahead"]) y = (i & 1) + 2, c = (i & 1) + 1 + 5;
                else if ([name isEqual:@"constantPlace"]) y = 3, c = 8;
                else if ([name isEqual:@"plain"]) y = 3, c = 6;
                else y = i + 1, c = i + 5;
                float expected = y + 100 * c;
                if ([name isEqual:@"inAnIf"] && !(w[n][1] & 1)) expected = -1;
                if ([name isEqual:@"choice"]) expected = w[n][1] > 2 ? y : c;
                if ([name isEqual:@"changes"]) { expected = y; for (unsigned k = 0; k + 1 < w[n][1]; ++k) expected += ((i + k) & 3) + 5; }
                if ([name isEqual:@"reading"]) expected = y;
                if ([name isEqual:@"writing"]) expected = i * 10 + n / 4 + 1;
                const float got = ((const float *)out.contents)[n];
                ++all;
                if (fabsf(expected - got) > 0.01f) { if (wrong++ < 4) printf("%s[%u]: element %u, %u steps: %g, should be %g\n", name.UTF8String, n, i, w[n][1], got, expected); }
            }
            printf("%s: %u wrong of %u%s\n", name.UTF8String, wrong, kCount, commands.error ? " (the commands failed)" : "");
            bad += wrong;
        }
        printf("arraytest on %s: %u of %u wrong\n", device.name.UTF8String, bad, all);
        return bad != 0;
    }
}
