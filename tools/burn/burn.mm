// burn SECONDS   plain arithmetic on the graphics processor, one command buffer of some milliseconds after the other: to run the battery down, or to warm it up.
#import <Metal/Metal.h>
#include <cstdio>
#include <cstdlib>
int main(int count, char **words)
{
    @autoreleasepool {
        const double seconds = count > 1 ? atof(words[1]) : 60;
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
            "kernel void burn(device float4 *out [[buffer(0)]], uint at [[thread_position_in_grid]]) {\n"
            "  float4 a = float4(at) * 1e-4f + float4(0.1f, 0.2f, 0.3f, 0.4f), b = a.yzwx;\n"
            "  for (int n = 0; n < 512; ++n) { a = fma(a, b, float4(0.37f)); b = fma(b.wxyz, float4(-0.61f), a); a = fract(a); }\n"
            "  out[at] = a + b; }" options:nil error:&error];
        id<MTLComputePipelineState> state = library ? [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"burn"] error:&error] : nil;
        if (!state) return printf("no program: %s\n", error.localizedDescription.UTF8String), 1;
        constexpr NSUInteger kItems = 1 << 18;
        id<MTLBuffer> out = [device newBufferWithLength:kItems * 16 options:MTLResourceStorageModePrivate];
        id<MTLCommandQueue> queue = [device newCommandQueue];
        const CFAbsoluteTime from = CFAbsoluteTimeGetCurrent();
        unsigned done = 0;
        while (CFAbsoluteTimeGetCurrent() - from < seconds) @autoreleasepool {
            id<MTLCommandBuffer> work = [queue commandBuffer];
            id<MTLComputeCommandEncoder> encoder = [work computeCommandEncoder];
            [encoder setComputePipelineState:state];
            [encoder setBuffer:out offset:0 atIndex:0];
            [encoder dispatchThreads:MTLSizeMake(kItems, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [encoder endEncoding];
            [work commit];
            [work waitUntilCompleted];
            if (work.status != MTLCommandBufferStatusCompleted) return printf("failed after %u: %s\n", done, work.error.localizedDescription.UTF8String), 1;
            ++done;
        }
        printf("%u pieces of work in %.0f s, %.1f ms each\n", done, seconds, seconds * 1000 / done);
    }
}
