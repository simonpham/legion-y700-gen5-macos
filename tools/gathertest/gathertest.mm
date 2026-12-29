// tools/gathertest: which four texels does a gather take when its coordinate lies at, or a hair below, a texel's centre? Apple's GPUs round the coordinate to the
// nearest 1/256 of a texel first, and filters in the camera's programs rely on it. Every texel holds its own column and row, so the right answer is known without
// another machine. Build: xcrun clang++ -arch arm64e -mmacosx-version-min=26.0 -std=c++20 -framework Foundation -framework Metal gathertest.mm -o gathertest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstring>
#include <initializer_list>

static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
constexpr sampler part(filter::nearest, address::clamp_to_edge), texels(filter::nearest, address::clamp_to_edge, coord::pixel);
kernel void normal(texture2d<float> t [[texture(0)]], constant float2 *at [[buffer(0)]], device float2 *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{ float4 v = t.gather(part, at[id] / float2(t.get_width(), t.get_height())); out[id] = float2(v.w, v.y); }
kernel void pixels(texture2d<float> t [[texture(0)]], constant float2 *at [[buffer(0)]], device float2 *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{ float4 v = t.gather(texels, at[id]); out[id] = float2(v.w, v.y); }
kernel void bound(texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], constant float2 *at [[buffer(0)]], device float2 *out [[buffer(1)]],
                  uint id [[thread_position_in_grid]])
{ float4 v = t.gather(s, at[id] / float2(t.get_width(), t.get_height())); out[id] = float2(v.w, v.y); }
kernel void layers(texture2d_array<float> t [[texture(1)]], constant float2 *at [[buffer(0)]], device float2 *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{ float4 v = t.gather(part, at[id] / float2(t.get_width(), t.get_height()), 1); out[id] = float2(v.w, v.y); }
)";

int main()
{
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:kSource options:nil error:&error];
        if (!library) return printf("no library: %s\n", error.description.UTF8String), 2;
        id<MTLCommandQueue> queue = [device newCommandQueue];
        unsigned bad = 0, all = 0;
        for (const unsigned side : {64u, 3024u}) {
            MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:64 height:side mipmapped:NO];
            d.usage = MTLTextureUsageShaderRead;
            id<MTLTexture> plain = [device newTextureWithDescriptor:d];
            d.textureType = MTLTextureType2DArray, d.arrayLength = 2;
            id<MTLTexture> array = [device newTextureWithDescriptor:d];
            NSMutableData *data = [NSMutableData dataWithLength:4ul * 64 * side];
            float *texel = (float *)data.mutableBytes;
            for (unsigned y = 0; y < side; ++y) for (unsigned x = 0; x < 64; ++x) texel[y * 64 + x] = float(y * 64 + x);
            const MTLRegion whole = MTLRegionMake2D(0, 0, 64, side);
            [plain replaceRegion:whole mipmapLevel:0 withBytes:texel bytesPerRow:256];
            [array replaceRegion:whole mipmapLevel:0 slice:1 withBytes:texel bytesPerRow:256 bytesPerImage:256ul * side];
            MTLSamplerDescriptor *s = [MTLSamplerDescriptor new];
            id<MTLSamplerState> sampler = [device newSamplerStateWithDescriptor:s];
            // How far from the centre, in texels, and whether the first texel is still the centre's own.
            struct Step { float away; bool own; const char *name; };
            const Step steps[] = {{0, true, "at the centre"}, {-1.0f / 2048, true, "1/2048 below"}, {-1.0f / 800, true, "1/800 below"}, {-1.0f / 256, false, "1/256 below"},
                                  {-0.25f, false, "1/4 below"}, {0.25f, true, "1/4 above"}, {1.0f / 2048, true, "1/2048 above"}};
            constexpr unsigned kSteps = sizeof steps / sizeof *steps, kPlaces = 40;
            id<MTLBuffer> at = [device newBufferWithLength:8 * kSteps * kPlaces options:MTLResourceStorageModeShared];
            id<MTLBuffer> out = [device newBufferWithLength:8 * kSteps * kPlaces options:MTLResourceStorageModeShared];
            float (*const a)[2] = (float (*)[2])at.contents;
            const auto row = [&](unsigned place) { return 2 + place * (side - 4) / kPlaces; };
            for (unsigned p = 0; p < kPlaces; ++p) for (unsigned n = 0; n < kSteps; ++n)
                a[p * kSteps + n][0] = float(4 + p) + 0.75f, a[p * kSteps + n][1] = float(row(p)) + 0.5f + steps[n].away;
            for (NSString *name in @[@"normal", @"pixels", @"bound", @"layers"]) {
                id<MTLComputePipelineState> pipeline = [device newComputePipelineStateWithFunction:[library newFunctionWithName:name] error:&error];
                if (!pipeline) { printf("%s: no program: %s\n", name.UTF8String, error.localizedDescription.UTF8String); ++bad; continue; }
                memset(out.contents, 0, out.length);
                id<MTLCommandBuffer> commands = [queue commandBuffer];
                id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
                [encoder setComputePipelineState:pipeline];
                [encoder setTexture:plain atIndex:0], [encoder setTexture:array atIndex:1], [encoder setSamplerState:sampler atIndex:0];
                [encoder setBuffer:at offset:0 atIndex:0], [encoder setBuffer:out offset:0 atIndex:1];
                [encoder dispatchThreads:MTLSizeMake(kSteps * kPlaces, 1, 1) threadsPerThreadgroup:MTLSizeMake(8, 1, 1)];
                [encoder endEncoding], [commands commit], [commands waitUntilCompleted];
                for (unsigned n = 0; n < kSteps; ++n) {
                    unsigned wrong = 0;
                    for (unsigned p = 0; p < kPlaces; ++p) {
                        const float *got = (const float *)out.contents + 2 * (p * kSteps + n);
                        const float first = float((row(p) - !steps[n].own) * 64 + 4 + p);        // the upper left one, and the lower right one
                        wrong += got[0] != first || got[1] != first + 65;
                    }
                    all += kPlaces, bad += wrong;
                    if (wrong) printf("%s, %u rows, %s: %u of %u wrong\n", name.UTF8String, side, steps[n].name, wrong, kPlaces);
                }
                if (commands.error) printf("%s: the commands failed\n", name.UTF8String), ++bad;
            }
        }
        printf("gathertest on %s: %u of %u wrong\n", device.name.UTF8String, bad, all);
        return bad != 0;
    }
}
