// tools/wildpointer: a program on the graphics chip that goes to an address nobody gave it. macOS promises that such a program fails or reads nothing, and that everything
// else goes on. wildpointer read|write ADDRESS...   Each address is one job; after it a good job shows that the chip still calculates.
// Build: clang++ -arch arm64e -mmacosx-version-min=26.0 -fobjc-arc -framework Foundation -framework Metal wildpointer.mm -o wildpointer
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>

static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
kernel void look(constant ulong &where [[buffer(0)]], device uint *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    out[id] = *reinterpret_cast<device uint *>(where + 4 * id) + 1;
}
kernel void change(constant ulong &where [[buffer(0)]], device uint *out [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    *reinterpret_cast<device uint *>(where + 4 * id) = 0x5a5a5a5a;
    out[id] = 1;
}
kernel void good(constant ulong &where [[buffer(0)]], device uint *out [[buffer(1)]], uint id [[thread_position_in_grid]]) { out[id] = id * 3; }
)";

int main(int count, char **words)
{
    @autoreleasepool {
        setvbuf(stdout, nullptr, _IONBF, 0);
        if (count < 3) return printf("wildpointer read|write ADDRESS...\n"), 2;
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:kSource options:nil error:&error];
        if (!library) return printf("no library: %s\n", error.description.UTF8String), 2;
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLBuffer> out = [device newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        id<MTLComputePipelineState> wild = [device newComputePipelineStateWithFunction:[library newFunctionWithName:!strcmp(words[1], "write") ? @"change" : @"look"] error:&error];
        id<MTLComputePipelineState> good = [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"good"] error:&error];
        if (!wild || !good) return printf("no program: %s\n", error.description.UTF8String), 2;
        unsigned bad = 0;
        printf("our own memory is at %#llx\n", out.gpuAddress);
        for (int n = 2; n < count; ++n) {
            uint64_t where = strtoull(words[n], nullptr, 0);
            for (id<MTLComputePipelineState> pipeline in @[wild, good]) {
                memset(out.contents, 0xee, 4096);
                id<MTLCommandBuffer> commands = [queue commandBuffer];
                id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
                [encoder setComputePipelineState:pipeline];
                [encoder setBytes:&where length:8 atIndex:0];
                [encoder setBuffer:out offset:0 atIndex:1];
                [encoder dispatchThreadgroups:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)];
                [encoder endEncoding];
                if (pipeline == wild) printf("%s %#llx: ", words[1], where);
                const double begin = CFAbsoluteTimeGetCurrent();
                [commands commit];
                [commands waitUntilCompleted];
                const double ms = (CFAbsoluteTimeGetCurrent() - begin) * 1000;
                const uint32_t *o = (const uint32_t *)out.contents;
                if (pipeline == wild) printf("%s after %.1f ms, result %#x; ", commands.error ? commands.error.localizedDescription.UTF8String : "no error", ms, o[0]);
                else {
                    bool right = !commands.error;
                    for (unsigned i = 0; i < 16; ++i) right = right && o[i] == i * 3;
                    printf("the next job is %s, %.1f ms\n", right ? "right" : "WRONG", ms);
                    bad += !right;
                }
            }
        }
        printf("wildpointer on %s: %u bad\n", device.name.UTF8String, bad);
        return bad != 0;
    }
}
