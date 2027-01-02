// tools/texbuffer: texture buffers (texture_buffer<...> over an MTLBuffer) of several formats and lengths: does what a shader writes arrive in the memory, and does it read what is there?
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o texbuffer texbuffer.mm && codesign -s - -f texbuffer
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstring>
#include <initializer_list>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
kernel void wu(texture_buffer<uint, access::write> b [[texture(0)]], uint i [[thread_position_in_grid]]) { b.write(uint4(i, i >> 3, i >> 5, i ^ 90) & 127, i); }
kernel void wf(texture_buffer<float, access::write> b [[texture(0)]], uint i [[thread_position_in_grid]]) { b.write(float4(uint4(i, i >> 3, i >> 5, i ^ 90) & 127) / 255.0f, i); }
kernel void wb(texture_buffer<uint, access::read_write> b [[texture(0)]], uint i [[thread_position_in_grid]]) { b.write(uint4(i, i >> 3, i >> 5, i ^ 90) & 127, i); }
kernel void ru(texture_buffer<uint, access::read> b [[texture(0)]], device uint4 *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { o[i] = b.read(i); }
kernel void rf(texture_buffer<float, access::read> b [[texture(0)]], device uint4 *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { o[i] = uint4(round(b.read(i) * 255.0f)); }
)";
int main(int argc, char **argv) // [MOST]: the longest one to look at (1048576)
{
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSError *err = nil; id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSource) options:nil error:&err]; if (!lib) return printf("%s\n", err.localizedDescription.UTF8String), 2;
        auto pipe = [&](NSString *n) { NSError *e = nil; id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:n] error:&e]; if (!p) printf("%s: %s\n", n.UTF8String, e.localizedDescription.UTF8String); return p; };
        id<MTLComputePipelineState> wu = pipe(@"wu"), wf = pipe(@"wf"), wb = pipe(@"wb"), ru = pipe(@"ru"), rf = pipe(@"rf");
        struct Format { const char *name; MTLPixelFormat f; uint32_t bytes, parts; char kind; } formats[] = {{"R8Uint", MTLPixelFormatR8Uint, 1, 1, 'u'}, {"R16Uint", MTLPixelFormatR16Uint, 2, 1, 'u'}, {"R32Uint", MTLPixelFormatR32Uint, 4, 1, 'u'}, {"RGBA8Uint", MTLPixelFormatRGBA8Uint, 4, 4, 'u'}, {"RGBA32Uint", MTLPixelFormatRGBA32Uint, 16, 4, 'u'},
            {"R8Unorm", MTLPixelFormatR8Unorm, 1, 1, 'n'}, {"RGBA8Unorm", MTLPixelFormatRGBA8Unorm, 4, 4, 'n'}, {"R32Float", MTLPixelFormatR32Float, 4, 1, 'f'}, {"RGBA16Float", MTLPixelFormatRGBA16Float, 8, 4, 'h'}, {"RGBA32Float", MTLPixelFormatRGBA32Float, 16, 4, 'f'}};
        int wrong = 0, looked = 0;
        auto part = [](const Format &f, const uint8_t *at, uint32_t k) -> double { const uint32_t size = f.bytes / f.parts; at += k * size; if (f.kind == 'f') { float x; memcpy(&x, at, 4); return round(x * 255.0); } if (f.kind == 'h') { __fp16 x; memcpy(&x, at, 2); return round(double(x) * 255.0); } uint32_t x = 0; memcpy(&x, at, size); return x; };
        for (const Format &f : formats) for (uint32_t width : {64u, 4096u, 16384u, 65536u, 1u << 20, 1u << 24}) for (int own = 0; own < 2; ++own) {
            const uint64_t bytes = uint64_t(width) * f.bytes; if (bytes > 1u << 28 || width > uint32_t(argc > 1 ? atoi(argv[1]) : 1 << 20)) continue;
            id<MTLBuffer> b = [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared], out = [dev newBufferWithLength:uint64_t(width) * 16 options:MTLResourceStorageModeShared]; memset(b.contents, 0xee, bytes);
            MTLTextureDescriptor *d = [MTLTextureDescriptor textureBufferDescriptorWithPixelFormat:f.f width:width resourceOptions:MTLResourceStorageModeShared usage:getenv("USAGE") ? MTLTextureUsage(atoi(getenv("USAGE"))) : MTLTextureUsageShaderWrite | MTLTextureUsageShaderRead];
            id<MTLTexture> t = own ? [dev newTextureWithDescriptor:d] : [b newTextureWithDescriptor:d offset:0 bytesPerRow:bytes]; if (!t) { printf("%-11s %8u %s: no texture\n", f.name, width, own ? "own" : "over"); ++wrong; continue; }
            const bool whole = f.kind == 'u'; id<MTLCommandBuffer> cb = [q commandBuffer];
            auto go = [&](id<MTLComputePipelineState> p) { id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:p]; [e setTexture:t atIndex:0]; [e setBuffer:out offset:0 atIndex:0]; [e dispatchThreads:MTLSizeMake(width, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding]; };
            go(whole ? wu : wf); go(whole ? ru : rf); [cb commit]; [cb waitUntilCompleted];
            uint32_t stored = 0, never = 0, seen = 0; for (uint32_t i = 0; i < width; ++i) { const uint32_t want[4] = {i & 127, (i >> 3) & 127, (i >> 5) & 127, (i ^ 90) & 127}; const uint32_t *o = (const uint32_t *)out.contents + i * 4; bool s = true, r = true; const uint8_t *at = (const uint8_t *)b.contents + uint64_t(i) * f.bytes;
                for (uint32_t k = 0; k < f.parts; ++k) s = s && part(f, at, k) == want[k], r = r && o[k] == want[k]; stored += !own && !s; never += !own && at[0] == 0xee && !s; seen += !r; }
            ++looked; const bool bad = stored || seen || cb.error; wrong += bad;
            if (bad) printf("%-11s %8u %s: in memory %u wrong (%u untouched), read by a shader %u wrong%s\n", f.name, width, own ? "own " : "over", stored, never, seen, cb.error ? ", error" : "");
        }
        (void)wb; printf("%s: %d wrong of %d\n", dev.name.UTF8String, wrong, looked); return wrong != 0;
    }
}
