// argpictest [ROUNDS=400]: does a compute job see the whole picture that the job before it wrote? One job fills a picture with this round's number, the next one in the same encoder
// reads it back and counts the pixels that still hold an older one. The picture is handed over directly or through an argument buffer, and lies in memory as the driver likes
// it (on Adreno compressed), or in rows in a buffer. Between the two nothing but Metal's own rule: in a serial encoder the second job sees what the first one wrote.
// Build: xcrun clang++ -arch arm64 -std=c++20 -fobjc-arc -O2 -framework Foundation -framework Metal argpictest.mm -o argpictest. Ends with exit 0 and "0 of N wrong".
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <string>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct Out { texture2d<float, access::write> t; }; struct In { texture2d<float> t; };
static float4 colour(uint n, uint2 g) { return float4(n & 255, (n >> 8) & 255, (g.x ^ g.y) & 255, 255) / 255; }
static void look(texture2d<float> t, uint n, uint2 g, device atomic_uint &old) { if (any(abs(t.read(g) - colour(n, g)) > 0.002f)) atomic_fetch_add_explicit(&old, 1, memory_order_relaxed); }
kernel void fillDirect(texture2d<float, access::write> t [[texture(0)]], constant uint &n [[buffer(1)]], uint2 g [[thread_position_in_grid]]) { t.write(colour(n, g), g); }
kernel void lookDirect(texture2d<float> t [[texture(0)]], constant uint &n [[buffer(1)]], device atomic_uint &old [[buffer(2)]], uint2 g [[thread_position_in_grid]]) { look(t, n, g, old); }
kernel void fillArgument(constant Out &a [[buffer(0)]], constant uint &n [[buffer(1)]], uint2 g [[thread_position_in_grid]]) { a.t.write(colour(n, g), g); }
kernel void lookArgument(constant In &a [[buffer(0)]], constant uint &n [[buffer(1)]], device atomic_uint &old [[buffer(2)]], uint2 g [[thread_position_in_grid]]) { look(a.t, n, g, old); }
)";
int main(int argc, char **argv) { @autoreleasepool {
  const int rounds = argc > 1 ? atoi(argv[1]) : 400; const NSUInteger W = 512, H = 512;
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil; id<MTLLibrary> lib = [d newLibraryWithSource:@(kSource) options:nil error:&e];
  if (!lib) { printf("FAILED: %s\n", e.localizedDescription.UTF8String); return 2; }
  id<MTLCommandQueue> q = [d newCommandQueue]; int wrong = 0, all = 0; printf("%s\n", d.name.UTF8String);
  for (const bool rows : {false, true}) for (const bool argOut : {false, true}) for (const bool argIn : {false, true}) for (const bool busy : {false, true}) {
    ++all; const std::string name = std::string(rows ? "rows in a buffer" : "the driver's layout") + ", written " + (argOut ? "through an argument buffer" : "directly") + ", read " + (argIn ? "through one" : "directly") + (busy ? ", two in turn" : "");
    id<MTLComputePipelineState> fill = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:argOut ? @"fillArgument" : @"fillDirect"] error:&e];
    id<MTLComputePipelineState> look = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:argIn ? @"lookArgument" : @"lookDirect"] error:&e];
    if (!fill || !look) { ++wrong; printf("WRONG %s: refused: %s\n", name.c_str(), e.localizedDescription.UTF8String); continue; }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:W height:H mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; td.storageMode = rows ? MTLStorageModeShared : MTLStorageModePrivate;
    id<MTLTexture> t[2]; for (int k = 0; k < 2; ++k) t[k] = rows ? [[d newBufferWithLength:W * H * 4 options:MTLResourceStorageModeShared] newTextureWithDescriptor:td offset:0 bytesPerRow:W * 4] : [d newTextureWithDescriptor:td];
    id<MTLBuffer> arg[2]; for (int k = 0; k < 2; ++k) { arg[k] = [d newBufferWithLength:64 options:MTLResourceStorageModeShared]; *(MTLResourceID *)arg[k].contents = t[k].gpuResourceID; }
    id<MTLBuffer> old = [d newBufferWithLength:4 * rounds options:MTLResourceStorageModeShared]; memset(old.contents, 0, old.length);
    id<MTLCommandBuffer> c = nil; id<MTLComputeCommandEncoder> k = nil; NSMutableArray *sent = [NSMutableArray array];
    for (int r = 0; r < rounds; ++r) {
      if (!k) { c = [q commandBuffer]; k = [c computeCommandEncoder]; }
      const uint32_t n = r + 1; const int w = busy ? r & 1 : 0; const MTLSize size = MTLSizeMake(W, H, 1), group = MTLSizeMake(8, 8, 1);
      [k setComputePipelineState:fill]; [k setBytes:&n length:4 atIndex:1];
      if (argOut) { [k setBuffer:arg[w] offset:0 atIndex:0]; [k useResource:t[w] usage:MTLResourceUsageWrite]; } else [k setTexture:t[w] atIndex:0];
      [k dispatchThreads:size threadsPerThreadgroup:group];
      [k setComputePipelineState:look]; [k setBytes:&n length:4 atIndex:1]; [k setBuffer:old offset:4 * r atIndex:2];
      if (argIn) { [k setBuffer:arg[w] offset:0 atIndex:0]; [k useResource:t[w] usage:MTLResourceUsageRead]; } else [k setTexture:t[w] atIndex:0];
      [k dispatchThreads:size threadsPerThreadgroup:group];
      if (r % 20 == 19 || r == rounds - 1) { [k endEncoding]; [c commit]; [sent addObject:c]; k = nil; }
    }
    NSString *error = nil; for (id<MTLCommandBuffer> b in sent) { [b waitUntilCompleted]; if (b.error) error = b.error.localizedDescription; }
    int bad = 0; unsigned most = 0; const uint32_t *o = (const uint32_t *)old.contents; for (int r = 0; r < rounds; ++r) { bad += o[r] != 0; most = MAX(most, o[r]); }
    if (bad || error) { ++wrong; printf("WRONG %s: %d of %d rounds, up to %u of %lu pixels from before %s\n", name.c_str(), bad, rounds, most, (unsigned long)(W * H), error ? error.UTF8String : ""); }
    else printf("ok    %s\n", name.c_str());
  }
  printf("%d of %d wrong\n", wrong, all); return wrong != 0;
}}
