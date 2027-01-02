// copyspeed [MB=64]: how fast kernels copy a buffer, when a thread copies 1 to 16 pieces of 16 bytes in a row, a struct, or a list in a loop; and how fast they only read or only write.
// Each copy is compared afterwards. BACKLOG 269.
// xcrun clang++ -arch arm64 -std=c++20 -fobjc-arc -O2 -framework Foundation -framework Metal copyspeed.mm -o copyspeed. Ends with exit 0 and "0 wrong".
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct Light { float3 pos; float range; float4 colour; uint kind; float a[7]; };
constant int K [[function_constant(0)]];
kernel void copyRow(device float4 *o [[buffer(0)]], device const float4 *i [[buffer(1)]], uint t [[thread_position_in_grid]]) {
  const uint s = t * K; float4 v[16]; for (int k = 0; k < K; ++k) v[k] = i[s + k]; for (int k = 0; k < K; ++k) o[s + k] = v[k]; }
kernel void copyStruct(device Light *o [[buffer(0)]], device const Light *i [[buffer(1)]], uint t [[thread_position_in_grid]]) { o[t] = i[t]; }
kernel void copyLoop(device float4 *o [[buffer(0)]], device const float4 *i [[buffer(1)]], constant uint &n [[buffer(2)]], uint t [[thread_position_in_grid]]) { for (uint k = 0; k < n; ++k) o[t * n + k] = i[t * n + k]; }
kernel void change(device float4 *o [[buffer(0)]], device const float4 *i [[buffer(1)]], uint t [[thread_position_in_grid]]) { const uint s = t * K; for (int k = 0; k < K; ++k) o[s + k] = i[s + k] * 1.0000001f; }
kernel void readRow(device float4 *o [[buffer(0)]], device const float4 *i [[buffer(1)]], uint t [[thread_position_in_grid]]) { const uint s = t * K; float4 a = 0; for (int k = 0; k < K; ++k) a += i[s + k]; if (a.x == 12345) o[t] = a; }
kernel void writeRow(device float4 *o [[buffer(0)]], uint t [[thread_position_in_grid]]) { const uint s = t * K; for (int k = 0; k < K; ++k) o[s + k] = float4(t); }
)";
int main(int argc, char **argv) { @autoreleasepool {
  const size_t bytes = (argc > 1 ? atoi(argv[1]) : 64) * 1048576ull; id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil; id<MTLLibrary> lib = [d newLibraryWithSource:@(kSource) options:nil error:&e]; if (!lib) { printf("%s\n", e.localizedDescription.UTF8String); return 2; }
  id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLBuffer> in = [d newBufferWithLength:bytes options:MTLResourceStorageModeShared], out = [d newBufferWithLength:bytes options:MTLResourceStorageModeShared]; float *w = (float *)in.contents; for (size_t k = 0; k < bytes / 4; ++k) w[k] = (float)((k * 2654435761u) >> 12);
  printf("%s, %zu MB, GB/s copied, read or written\n", d.name.UTF8String, bytes >> 20); int wrong = 0;
  const auto run = [&](NSString *name, int k, size_t each, bool copies) {
    MTLFunctionConstantValues *c = [MTLFunctionConstantValues new]; [c setConstantValue:&k type:MTLDataTypeInt atIndex:0]; id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:name constantValues:c error:&e] error:&e]; if (!p) { printf("%s refused\n", name.UTF8String); ++wrong; return; }
    const size_t threads = bytes / each; double best = 1e9; if (copies) memset(out.contents, 0, bytes);
    for (int r = 0; r < 6; ++r) { id<MTLCommandBuffer> b = [q commandBuffer]; id<MTLComputeCommandEncoder> n = [b computeCommandEncoder]; [n setComputePipelineState:p]; [n setBuffer:out offset:0 atIndex:0]; [n setBuffer:in offset:0 atIndex:1]; const uint32_t m = k; [n setBytes:&m length:4 atIndex:2];
      [n dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)]; [n endEncoding]; [b commit]; [b waitUntilCompleted]; best = std::min(best, b.GPUEndTime - b.GPUStartTime); }
    const bool same = !copies || !memcmp(in.contents, out.contents, threads * each); wrong += !same; printf("  %-10s %2d x 16: %6.1f%s\n", name.UTF8String, (int)(each / 16), threads * each / best / 1e9, same ? "" : "  WRONG"); };
  for (int k : std::initializer_list<int>{1, 2, 3, 4, 5, 8, 16}) run(@"copyRow", k, 16 * k, true); run(@"copyStruct", 0, 80, true); for (int k : std::initializer_list<int>{1, 4, 16}) run(@"copyLoop", k, 16 * k, true);
  for (int k : std::initializer_list<int>{1, 4, 8}) run(@"change", k, 16 * k, false); for (int k : std::initializer_list<int>{1, 4, 8}) run(@"readRow", k, 16 * k, false); for (int k : std::initializer_list<int>{1, 4, 8}) run(@"writeRow", k, 16 * k, false);
  id<MTLCommandBuffer> b = [q commandBuffer]; id<MTLBlitCommandEncoder> n = [b blitCommandEncoder]; [n copyFromBuffer:in sourceOffset:0 toBuffer:out destinationOffset:0 size:bytes]; [n endEncoding]; [b commit]; [b waitUntilCompleted]; printf("  blit             : %6.1f\n", bytes / (b.GPUEndTime - b.GPUStartTime) / 1e9);
  printf("%d wrong\n", wrong); return wrong != 0;
}}
