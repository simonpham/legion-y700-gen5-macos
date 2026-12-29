// tools/scratchtest: what does a compute shader with private memory cost a program that only prepares it?
// scratchtest: footprint before, after preparing it, after running it once, and whether its result is right. No window, nothing stays.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <mach/mach.h>
static double megabytes(void)
{
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) ? -1 : info.phys_footprint / 1048576.0;
}
static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "kernel void scratch(device uint *out [[buffer(0)]], constant uint &seed [[buffer(1)]], uint at [[thread_position_in_grid]]) {\n"
    "  uint table[SIZE]; for (uint i = 0; i < SIZE; ++i) table[i] = i * seed + at;\n"
    "  for (uint i = 0; i < 64; ++i) table[(at * 7 + i * seed) % SIZE] ^= table[(at + i * 13) % SIZE];\n"
    "  uint sum = 0; for (uint i = 0; i < SIZE; ++i) sum = sum * 31 + table[i]; out[at] = sum; }\n";
int main(void)
{
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLBuffer> out = [device newBufferWithLength:4096 * 4 options:MTLResourceStorageModeShared];
        printf("%s: %.1f MB before\n", device.name.UTF8String, megabytes());
        int bad = 0;
        for (uint32_t size = 128; size <= 1024; size *= 8) {
            NSError *error = nil;
            MTLCompileOptions *options = [MTLCompileOptions new];
            options.preprocessorMacros = @{@"SIZE": @(size)};
            id<MTLLibrary> library = [device newLibraryWithSource:kSource options:options error:&error];
            id<MTLFunction> function = [library newFunctionWithName:@"scratch"];
            id<MTLComputePipelineState> state = function ? [device newComputePipelineStateWithFunction:function error:&error] : nil;
            if (!state) { printf("%u bytes an item: %s\n", size * 4, error.localizedDescription.UTF8String); ++bad; continue; }
            const double prepared = megabytes();
            uint32_t seed = 2654435761u;
            id<MTLCommandBuffer> work = [queue commandBuffer];
            id<MTLComputeCommandEncoder> encoder = [work computeCommandEncoder];
            [encoder setComputePipelineState:state];
            [encoder setBuffer:out offset:0 atIndex:0];
            [encoder setBytes:&seed length:4 atIndex:1];
            [encoder dispatchThreads:MTLSizeMake(4096, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [encoder endEncoding];
            [work commit];
            [work waitUntilCompleted];
            uint32_t wrong = 0, *table = malloc(size * 4);
            for (uint32_t at = 0; at < 4096; ++at) {
                uint32_t sum = 0;
                for (uint32_t i = 0; i < size; ++i) table[i] = i * seed + at;
                for (uint32_t i = 0; i < 64; ++i) table[(at * 7 + i * seed) % size] ^= table[(at + i * 13) % size];
                for (uint32_t i = 0; i < size; ++i) sum = sum * 31 + table[i];
                wrong += ((uint32_t *)out.contents)[at] != sum;
            }
            free(table);
            printf("%u bytes an item: %.1f MB prepared, %.1f MB after running it, %u of 4096 wrong%s\n", size * 4, prepared, megabytes(), wrong,
                   work.error ? work.error.localizedDescription.UTF8String : "");
            bad += wrong || work.error;
        }
        return bad != 0;
    }
}
